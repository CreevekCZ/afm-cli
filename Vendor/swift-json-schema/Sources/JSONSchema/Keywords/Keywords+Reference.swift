import Foundation
import OrderedCollections

protocol ReferenceKeyword: CoreKeyword {
  func validate(
    _ input: JSONValue,
    at instanceLocation: JSONPointer,
    using annotations: inout AnnotationContainer,
    with context: Context,
    baseURI: URL?
  ) throws(ValidationIssue)
}

extension Keywords {
  package struct Reference: ReferenceKeyword {
    package static let name = "$ref"

    package let value: JSONValue
    package let context: KeywordContext
    private let referenceURI: String
    private let resolver: ReferenceResolver

    package init(value: JSONValue, context: KeywordContext) {
      self.value = value
      self.context = context
      self.referenceURI = value.string ?? ""
      self.resolver = ReferenceResolver(
        context: context.context,
        referenceURI: referenceURI,
        location: context.location,
        baseURI: context.uri
      )
    }

    func validate(
      _ input: JSONValue,
      at instanceLocation: JSONPointer,
      using annotations: inout AnnotationContainer,
      with context: Context,
      baseURI: URL?
    ) throws(ValidationIssue) {
      let schema: Schema
      do {
        schema = try resolver.resolveSchema(for: referenceURI, isDynamic: false)
      } catch let error as ValidationIssue {
        throw error
      } catch let error as ReferenceResolverError {
        throw .invalidReference(error.description)
      } catch {
        throw .invalidReference("Unable to resolve schema -- \(error)")
      }

      var refAnnotations = AnnotationContainer()
      let result = SchemaEvaluation.$referenceKeyword.withValue(Self.name) {
        schema.validate(input, at: instanceLocation, annotations: &refAnnotations)
      }
      if let evaluationErrors = result.evaluationErrors, !evaluationErrors.isEmpty {
        throw .evaluationFailed(
          errors: evaluationErrors.map {
            $0.prefixedKeywordLocation(with: self.context.location, removingBase: schema.location)
          }
        )
      }
      if !result.isValid {
        let prefixedErrors =
          result.errors?
          .map {
            $0.prefixedKeywordLocation(with: self.context.location, removingBase: schema.location)
          } ?? []
        throw ValidationIssue.referenceValidationFailure(
          ref: referenceURI,
          errors: prefixedErrors
        )
      }
      annotations.merge(refAnnotations)
    }
  }

  package struct DynamicReference: ReferenceKeyword {
    package static let name = "$dynamicRef"

    package let value: JSONValue
    package let context: KeywordContext
    private let referenceURI: String
    private let resolver: ReferenceResolver

    package init(value: JSONValue, context: KeywordContext) {
      self.value = value
      self.context = context
      self.referenceURI = value.string ?? ""
      self.resolver = ReferenceResolver(
        context: context.context,
        referenceURI: referenceURI,
        location: context.location,
        baseURI: context.uri
      )
    }

    func validate(
      _ input: JSONValue,
      at instanceLocation: JSONPointer,
      using annotations: inout AnnotationContainer,
      with context: Context,
      baseURI: URL?
    ) throws(ValidationIssue) {
      let schema: Schema
      do {
        schema = try resolver.resolveSchema(for: referenceURI, isDynamic: true)
      } catch let error as ValidationIssue {
        throw error
      } catch let error as ReferenceResolverError {
        throw .invalidReference(error.description)
      } catch {
        throw .invalidReference("Unable to resolve schema -- \(error)")
      }

      var refAnnotations = AnnotationContainer()
      let result = SchemaEvaluation.$referenceKeyword.withValue(Self.name) {
        schema.validate(input, at: instanceLocation, annotations: &refAnnotations)
      }
      if let evaluationErrors = result.evaluationErrors, !evaluationErrors.isEmpty {
        throw .evaluationFailed(
          errors: evaluationErrors.map {
            $0.prefixedKeywordLocation(with: self.context.location, removingBase: schema.location)
          }
        )
      }
      if !result.isValid {
        let prefixedErrors =
          result.errors?
          .map {
            $0.prefixedKeywordLocation(with: self.context.location, removingBase: schema.location)
          } ?? []
        throw ValidationIssue.referenceValidationFailure(
          ref: referenceURI,
          errors: prefixedErrors
        )
      }
      annotations.merge(refAnnotations)
    }
  }
}

extension URL {
  /// Returns the URL without the fragment part (everything before the `#`)
  var withoutFragment: URL? {
    var components = URLComponents(url: self, resolvingAgainstBaseURL: true)
    components?.fragment = nil  // Remove the fragment part
    return components?.url  // Rebuild the URL without the fragment
  }
}

enum ReferenceResolverError: Error, CustomStringConvertible {
  case invalidReferenceURI(String)
  case metaSchemaLoadFailed(Error)
  case unresolvedReference(URL)

  var description: String {
    switch self {
    case .invalidReferenceURI(let uri):
      return "Invalid reference URI: \(uri)"
    case .metaSchemaLoadFailed(let error):
      return "Failed to load metaschema: \(error)"
    case .unresolvedReference(let url):
      return "Unable to resolve $ref '\(url.absoluteString)'"
    }
  }
}

struct ReferenceResolver {
  let context: Context
  let referenceURI: String
  let location: JSONPointer
  let baseURI: URL

  func resolveSchema(for refURI: String, isDynamic: Bool) throws -> Schema {
    // Resolve the reference URI against the base URI
    guard let refURL = URL(string: refURI, relativeTo: baseURI)?.absoluteURL else {
      throw ReferenceResolverError.invalidReferenceURI(refURI)
    }
    // Resolving the lexical target first registers anchors in an external
    // resource, including on its first use in this context.
    let initial = try schema(for: refURL)

    if isDynamic, let fragment = try decodedFragment(of: refURL), !fragment.isEmpty {
      // Per JSON Schema 2020-12 §8.2.3.2, a `$dynamicRef` only triggers
      // dynamic-scope traversal if the reference's INITIAL TARGET resource
      // (the resource that `$dynamicRef` would land in when treated as a
      // regular `$ref`) also defines a matching `$dynamicAnchor`
      // ("bookending"). If not, the reference behaves like a regular `$ref`
      // to a same-named `$anchor`.
      //
      // We detect bookending by checking whether the resource identified by
      // `refURL` (without fragment) registered a `$dynamicAnchor` of this
      // name in `documentDynamicAnchors`.
      let targetResourceURL = (initial.schema as? ObjectSchema)?.uri?.withoutFragment ?? refURL.withoutFragment ?? refURL
      let isBookended =
        context.documentDynamicAnchors[targetResourceURL]?[fragment] != nil
      if isBookended {
        for scope in context.dynamicScopes {
          if let entry = scope[fragment] {
            // Resolve the override statically by its canonical anchor URI.
            // Building it against its already-resolved base would apply a
            // relative $id a second time.
            var canonical = URLComponents(url: entry.baseURI, resolvingAgainstBaseURL: true)
            canonical?.fragment = fragment
            guard let override = canonical?.url else {
              throw ReferenceResolverError.unresolvedReference(refURL)
            }
            return try schema(for: override)
          }
        }
      }
    }

    // Fallback to regular reference resolution
    // Attempt to retrieve the schema from cache or resolve it
    return initial
  }

  private func schema(for refURL: URL) throws -> Schema {
    let referenceURL = refURL.withoutFragment ?? refURL
    let fragment = try decodedFragment(of: refURL)

    // Fetch the base schema
    let baseSchema = try fetchSchema(for: referenceURL)

    if let resolved = try resolveFragmentOrAnchor(
      for: refURL,
      fragment: fragment,
      in: baseSchema
    ) {
      return resolved
    }

    if let fragment, !fragment.isEmpty {
      throw ReferenceResolverError.unresolvedReference(refURL)
    }
    return baseSchema
  }

  private func decodedFragment(of url: URL) throws -> String? {
    var encoded = URLComponents(url: url, resolvingAgainstBaseURL: true)?.percentEncodedFragment
    if encoded == nil, url.scheme == "urn", let separator = referenceURI.firstIndex(of: "#") {
      encoded = String(referenceURI[referenceURI.index(after: separator)...])
    }
    guard let encoded else { return nil }
    guard let fragment = encoded.removingPercentEncoding else {
      throw ReferenceResolverError.invalidReferenceURI(url.absoluteString)
    }
    return fragment
  }

  private func fetchSchema(for referenceURL: URL) throws -> Schema {
    if let cached = cachedSchema(for: referenceURL) { return cached }
    if let identified = try resolveIdentifier(for: referenceURL) { return identified }
    if let remote = try loadRemoteSchema(for: referenceURL) { return remote }
    if let meta = try loadMetaSchemaIfNeeded(referenceURL) { return meta }
    if let workaround = try resolveURNWorkaround(for: referenceURL) { return workaround }
    throw ReferenceResolverError.unresolvedReference(referenceURL)
  }

  private func loadMetaSchemaIfNeeded(_ referenceURL: URL) throws -> Schema? {
    do {
      let bundled = try context.dialect.bundledSchemaResources()
      guard bundled[referenceURL.absoluteString] != nil else { return nil }
      // The meta-schema's dynamic references must retain the caller's scope.
      context.registerBundledResources(bundled)
      return try loadRemoteSchema(for: referenceURL)
    } catch {
      throw ReferenceResolverError.metaSchemaLoadFailed(error)
    }
  }

  private func cachedSchema(for referenceURL: URL) -> Schema? {
    context.schemaCache[referenceURL.absoluteString]
  }

  private func resolveIdentifier(for referenceURL: URL) throws -> Schema? {
    guard let identifierLocation = context.identifierRegistry[referenceURL] else { return nil }
    guard let document = context.documentCache[identifierLocation.document],
      let value = document.value(at: identifierLocation.pointer)
    else {
      throw ReferenceResolverError.unresolvedReference(referenceURL)
    }
    let schema = try Schema(
      rawSchema: value,
      location: identifierLocation.pointer,
      context: context,
      baseURI: identifierLocation.document
    )
    context.cacheSchema(schema, at: referenceURL.absoluteString)
    return schema
  }

  private func loadRemoteSchema(for referenceURL: URL) throws -> Schema? {
    guard let rawSchema = context.remoteSchemaStorage[referenceURL.absoluteString] else {
      return nil
    }
    let schema = try Schema(
      rawSchema: rawSchema,
      location: .init(),
      context: context,
      baseURI: referenceURL
    )
    let uri = (schema.schema as? ObjectSchema)?.uri?.absoluteString ?? referenceURL.absoluteString
    context.cacheSchema(schema, at: uri)
    return schema
  }

  private func resolveURNWorkaround(for referenceURL: URL) throws -> Schema? {
    guard referenceURL.scheme == "urn",
      referenceURI.hasPrefix("#") || referenceURI.hasPrefix(baseURI.absoluteString)
    else { return nil }
    guard let identifierLocation = context.identifierRegistry[baseURI],
      let document = context.documentCache[identifierLocation.document],
      let value = document.value(at: identifierLocation.pointer)
    else {
      throw ReferenceResolverError.unresolvedReference(referenceURL)
    }
    let schema = try Schema(
      rawSchema: value,
      location: identifierLocation.pointer,
      context: context,
      baseURI: identifierLocation.document
    )
    context.cacheSchema(schema, at: referenceURL.absoluteString)
    return schema
  }

  private func resolveFragmentOrAnchor(
    for referenceURL: URL,
    fragment: String?,
    in baseSchema: Schema
  ) throws -> Schema? {
    guard let fragment, !fragment.isEmpty else { return nil }
    if fragment.hasPrefix("/") {
      let pointer = JSONPointer(from: fragment)
      return try resolveSchemaFragment(relative: pointer, in: baseSchema)
    }
    var canonical = (baseSchema.schema as? ObjectSchema)?.uri.flatMap {
      URLComponents(url: $0, resolvingAgainstBaseURL: true)
    }
    canonical?.fragment = fragment
    guard let anchor = context.anchors[referenceURL] ?? canonical?.url.flatMap({ context.anchors[$0] }),
          anchor.path.starts(with: baseSchema.location.path)
    else { throw ReferenceResolverError.unresolvedReference(referenceURL) }
    return try resolveSchemaFragment(relative: anchor.relative(toBase: baseSchema.location), in: baseSchema)
  }

  private func resolveSchemaFragment(
    relative pointer: JSONPointer,
    in schema: Schema
  ) throws -> Schema? {
    if pointer.isRoot { return schema }
    guard let target = schema.rawSchema.value(at: pointer) else { return nil }

    var base = (schema.schema as? ObjectSchema)?.uri ?? schema.documentURL
    var ancestor = JSONPointer()
    for component in pointer.path.dropLast() {
      ancestor.append(component)
      if let id = schema.rawSchema.value(at: ancestor)?.member(named: "$id")?.string,
         let uri = URL(string: id, relativeTo: base)?.absoluteURL {
        base = uri
      }
    }
    return try Schema(
      rawSchema: target,
      location: schema.location.appending(pointer: pointer),
      context: context,
      baseURI: base
    )
  }
}
