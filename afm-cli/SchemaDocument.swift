import Foundation
import JSONSchema
import OrderedJSON
import OrderedCollections
import Darwin

/// Lossless source of truth. Apple's schema is only optional generation guidance.
struct SchemaDocument: Sendable {
    let root: JSONValue
    let baseURI: URL
    let resources: [String: JSONValue]
    let modelResources: [String: JSONValue]
    let externalDocuments: [URL: JSONValue]

    static func load(_ input: String) throws -> Self {
        try SchemaGraph().load(input)
    }

    func validator() throws -> Schema {
        let context = Context(dialect: .draft2020_12, remoteSchema: resources)
        let schema = try Schema(rawSchema: root, context: context, baseURI: baseURI)
        // Register canonical identifiers using their actual retrieval URI.
        // Treating a canonical alias as the document URL can apply a relative
        // $id a second time and change the meaning of references.
        for (uri, value) in externalDocuments {
            _ = try Schema(rawSchema: value, context: context, baseURI: uri)
        }
        return schema
    }

    func instructions() throws -> String {
        let rootText = try SchemaSyntax.forModel(root).serialized()
        let extra = try modelResources.sorted { $0.key < $1.key }.map {
            "Resource \($0.key): \(try SchemaSyntax.forModel($0.value).serialized())"
        }.joined(separator: "\n")
        return """
        Return exactly one JSON value satisfying this JSON Schema (Draft 2020-12).
        Treat schema constraints as mandatory. Keep bounded strings comfortably below maxLength
        while respecting minLength. Use natural-language text for prose fields.
        Schema: \(rootText)
        \(extra)
        """
    }

    func validatedOutput(_ output: String) throws -> String {
        guard output.utf8.count <= 1_048_576 else { throw GenerationFailure.invalidOutput("Response exceeds 1 MiB.") }
        let text = Self.unfenced(output)
        let value: JSONValue
        do { value = try JSONValue.parse(text) } catch { throw GenerationFailure.invalidOutput("Response is not exactly one valid JSON value.") }
        let result = try validator().validate(value)
        guard result.isEvaluationComplete else {
            throw GenerationFailure.schema("Schema evaluation could not complete: \(Self.feedback(result))")
        }
        guard result.isValid else { throw GenerationFailure.invalidOutput(Self.feedback(result)) }
        return try value.serialized()
    }

    static func unfenced(_ output: String) -> String {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = text.components(separatedBy: "\n")
        guard lines.count >= 3, ["```", "```json"].contains(lines[0]), lines.last == "```" else { return text }
        return lines.dropFirst().dropLast().joined(separator: "\n")
    }

    static func feedback(_ result: ValidationResult) -> String {
        func leaves(_ errors: [ValidationError]) -> [ValidationError] {
            errors.flatMap { error in
                if let nested = error.errors, !nested.isEmpty { return leaves(nested) }
                return [error]
            }
        }
        return String(leaves(result.errors ?? []).prefix(6).map {
            "\($0.instanceLocation) [\($0.keyword)]: \($0.message)"
        }.joined(separator: "\n").prefix(2_000))
    }
}

/// Resolves a bounded, offline graph. URI identifiers are not network requests.
private final class SchemaGraph {
    var resources: [String: JSONValue] = [:]
    var anchors: [String: JSONValue] = [:]
    var references: [URL] = []
    var externalDocuments: [URL: JSONValue] = [:]
    var documentCount = 0
    var totalBytes = 0
    let meta: Schema
    let builtins: [String: JSONValue]

    init() throws {
        meta = try Dialect.draft2020_12.loadMetaSchema()
        builtins = try Dialect.draft2020_12.bundledSchemaResources()
    }

    func load(_ input: String) throws -> SchemaDocument {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let possibleJSON = trimmed.hasPrefix("\u{FEFF}") ? String(trimmed.dropFirst()) : trimmed
        let path = URL(fileURLWithPath: trimmed).standardizedFileURL
        let inline = Self.isInline(possibleJSON, path: path)
        let base = inline
            ? URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".afm-inline-schema.json")
            : path
        let root = try addDocument(inline ? Data(possibleJSON.utf8) : read(base), at: base)
        let modelResources = try discoverReferences(rootURI: base)
        let result = SchemaDocument(root: root, baseURI: base, resources: resources, modelResources: modelResources,
                                    externalDocuments: externalDocuments)
        _ = try result.validator()
        return result
    }

    private static func isInline(_ input: String, path: URL) -> Bool {
        guard input.hasPrefix("{") || input.hasPrefix("[") || ["true", "false"].contains(input) else { return false }
        return !FileManager.default.fileExists(atPath: path.path) || (try? JSONValue.parse(input)) != nil
    }

    private func discoverReferences(rootURI: URL) throws -> [String: JSONValue] {
        var installedBuiltins = false
        var remaining = OrderedSet<URL>()
        var index = 0
        repeat {
            while index < references.count {
                remaining.append(try withoutFragment(references[index]))
                index += 1
            }
            var advanced = false
            for document in remaining {
                let key = document.absoluteString
                guard resources[key] == nil, document.isFileURL,
                      document.host == nil || document.host == "localhost",
                      FileManager.default.fileExists(atPath: document.path)
                else { continue }
                externalDocuments[document] = try addDocument(read(document), at: document)
                advanced = true
            }
            if advanced { continue }
            if !installedBuiltins && remaining.contains(where: { resources[$0.absoluteString] == nil && builtins[$0.absoluteString] != nil }) {
                installedBuiltins = true
                try installBundledResources()
                continue
            }
            break
        } while true
        for reference in references { try checkTarget(reference) }
        // Absolute identifiers for embedded resources can appear in the model's
        // schema. Relative JSON Pointers already have their document inline.
        var modelResources: [String: JSONValue] = [:]
        for uri in remaining where uri != rootURI {
            let key = uri.absoluteString
            if builtins[key] == nil, let resource = resources[key], resource != resources[rootURI.absoluteString] {
                modelResources[key] = resource
            }
        }
        return modelResources
    }

    private func installBundledResources() throws {
        for (key, value) in builtins where resources[key] == nil {
            resources[key] = value
            if let uri = URL(string: key) { try scan(value, base: uri) }
        }
    }

    func read(_ url: URL) throws -> Data {
        let descriptor = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            throw GenerationFailure.schema("Cannot open schema file \(url.path): \(String(cString: strerror(errno)))")
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= 1_048_576 else {
            throw GenerationFailure.schema("Schema must be a regular file no larger than 1 MiB: \(url.path)")
        }
        return try handle.read(upToCount: 1_048_577) ?? Data()
    }

    func addDocument(_ data: Data, at uri: URL) throws -> JSONValue {
        documentCount += 1
        totalBytes += data.count
        guard documentCount <= 64, data.count <= 1_048_576, totalBytes <= 8_388_608 else {
            throw GenerationFailure.schema("Schema graph exceeds limits (64 files, 1 MiB/file, 8 MiB total).")
        }
        let raw: JSONValue
        do {
            raw = try Self.normalizedDialect(JSONValue.parse(Self.utf8JSON(data)))
        } catch let failure as GenerationFailure {
            throw failure
        } catch {
            throw GenerationFailure.schema("Invalid JSON schema at \(uri.path): \(error)")
        }
        let result = meta.validate(raw)
        guard result.isEvaluationComplete, result.isValid else {
            throw GenerationFailure.schema("Invalid schema at \(uri.path): \(SchemaDocument.feedback(result))")
        }
        resources[uri.absoluteString] = raw
        try scan(raw, base: uri)
        return raw
    }

    private static func utf8JSON(_ data: Data) throws -> Data {
        let prefix = Array(data.prefix(4))
        if prefix.starts(with: [0xEF, 0xBB, 0xBF]) { return Data(data.dropFirst(3)) }
        let encoding: String.Encoding
        let offset: Int
        switch prefix {
        case [0, 0, 0xFE, 0xFF]: (encoding, offset) = (.utf32BigEndian, 4)
        case [0xFF, 0xFE, 0, 0]: (encoding, offset) = (.utf32LittleEndian, 4)
        case _ where prefix.starts(with: [0xFE, 0xFF]): (encoding, offset) = (.utf16BigEndian, 2)
        case _ where prefix.starts(with: [0xFF, 0xFE]): (encoding, offset) = (.utf16LittleEndian, 2)
        case _ where prefix.count == 4 && prefix.starts(with: [0, 0, 0]):
            (encoding, offset) = (.utf32BigEndian, 0)
        case _ where prefix.count == 4 && prefix.suffix(3).elementsEqual([0, 0, 0]):
            (encoding, offset) = (.utf32LittleEndian, 0)
        case _ where prefix.count >= 2 && prefix[0] == 0:
            (encoding, offset) = (.utf16BigEndian, 0)
        case _ where prefix.count >= 2 && prefix[1] == 0:
            (encoding, offset) = (.utf16LittleEndian, 0)
        default: return data
        }
        guard let decoded = String(data: data.dropFirst(offset), encoding: encoding) else {
            throw GenerationFailure.schema("Invalid Unicode encoding in schema.")
        }
        return Data(decoded.utf8)
    }

    private static func normalizedDialect(_ schema: JSONValue) throws -> JSONValue {
        guard var object = schema.object, let declaration = object["$schema"]?.string else { return schema }
        let uri = declaration.hasSuffix("#") ? String(declaration.dropLast()) : declaration
        if ["http://json-schema.org/draft-07/schema", "https://json-schema.org/draft-07/schema"].contains(uri) {
            try SchemaSyntax.validateDraft7Subset(schema)
        } else if uri != Dialect.draft2020_12.rawValue {
            throw GenerationFailure.schema("Unsupported JSON Schema dialect: \(declaration). Use Draft 2020-12.")
        }
        object["$schema"] = .string(Dialect.draft2020_12.rawValue)
        return .object(object)
    }

    func scan(_ value: JSONValue, base: URL) throws {
        guard let object = value.object else { return }
        let scope = try object["$id"]?.string.map {
            let identifier = try resolve($0, base: base)
            return identifier.fragment?.isEmpty == true ? try withoutFragment(identifier) : identifier
        } ?? base
        if object["$id"] != nil {
            if let builtin = builtins[scope.absoluteString], builtin != value {
                throw GenerationFailure.schema("Schema identifier is reserved for a bundled meta-schema: \(scope)")
            }
            if let existing = resources[scope.absoluteString], existing != value {
                throw GenerationFailure.schema("Conflicting schema identifier: \(scope)")
            }
            resources[scope.absoluteString] = value
        }
        if let dialect = object["$schema"]?.string, dialect != Dialect.draft2020_12.rawValue {
            throw GenerationFailure.schema("Unsupported JSON Schema dialect: \(dialect). Use Draft 2020-12.")
        }
        for name in ["$anchor", "$dynamicAnchor"] {
            if let anchor = object[name]?.string { try registerAnchor(anchor, value: value, scope: scope) }
        }
        for name in ["$ref", "$dynamicRef"] {
            if let ref = object[name]?.string { references.append(try resolve(ref, base: scope)) }
        }
        if let pattern = object["pattern"]?.string { try checkPattern(pattern) }
        try scanChildren(value, scope: scope)
    }

    func scanChildren(_ value: JSONValue, scope: URL) throws {
        guard let object = value.object else { return }
        for name in SchemaSyntax.maps {
            if let children = object[name]?.object {
                for (key, child) in children {
                    if name == "patternProperties" { try checkPattern(key) }
                    try scan(child, base: scope)
                }
            }
        }
        for name in SchemaSyntax.children {
            if let child = object[name] { try scan(child, base: scope) }
        }
        for name in SchemaSyntax.arrays {
            for child in object[name]?.array ?? [] { try scan(child, base: scope) }
        }
    }

    func checkPattern(_ pattern: String) throws {
        guard ECMARegex(pattern) != nil else { throw GenerationFailure.schema("Invalid ECMA-262 pattern: \(pattern)") }
    }

    func registerAnchor(_ anchor: String, value: JSONValue, scope: URL) throws {
        let key = try resolve("#" + anchor, base: scope).absoluteString
        if let previous = anchors[key], previous != value {
            throw GenerationFailure.schema("Conflicting schema anchor: \(key)")
        }
        anchors[key] = value
    }

    func resolve(_ ref: String, base: URL) throws -> URL {
        guard let url = URL(string: ref, relativeTo: base)?.absoluteURL else {
            throw GenerationFailure.schema("Invalid reference URI: \(ref)")
        }
        return url
    }

    func withoutFragment(_ url: URL) throws -> URL {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: true)
        components?.fragment = nil
        guard let result = components?.url else { throw GenerationFailure.schema("Invalid schema URI: \(url)") }
        return result
    }

    func checkTarget(_ reference: URL) throws {
        let documentURI = try withoutFragment(reference)
        guard let root = resources[documentURI.absoluteString] else {
            let detail = reference.isFileURL ? "Local schema file was not found." : "Network schema retrieval is disabled."
            throw GenerationFailure.schema("Unresolved reference \(reference). \(detail)")
        }
        let encodedFragment = URLComponents(url: reference, resolvingAgainstBaseURL: true)?.percentEncodedFragment ?? ""
        guard let fragment = encodedFragment.removingPercentEncoding else {
            throw GenerationFailure.schema("Invalid reference fragment encoding: \(reference)")
        }
        let target: JSONValue
        if fragment.hasPrefix("/") {
            guard fragment.range(of: #"~(?:[^01]|$)"#, options: .regularExpression) == nil else {
                throw GenerationFailure.schema("Invalid JSON Pointer escape: \(reference)")
            }
            let parts = fragment.dropFirst().components(separatedBy: "/").map {
                $0.replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~")
            }
            guard let schema = pointedSchema(in: root, at: parts[...]) else {
                throw GenerationFailure.schema("Unresolved JSON Pointer to a schema: \(reference)")
            }
            target = schema
        } else if !fragment.isEmpty {
            let normalized = try resolve("#" + fragment, base: documentURI)
            guard let anchored = anchors[normalized.absoluteString] ?? aliasAnchor(fragment, in: root, at: documentURI) else {
                throw GenerationFailure.schema("Unresolved schema anchor: \(reference)")
            }
            target = anchored
        } else {
            target = root
        }
        guard target.object != nil || target.boolean != nil else {
            throw GenerationFailure.schema("Reference does not identify a schema: \(reference)")
        }
    }

    private func aliasAnchor(_ fragment: String, in root: JSONValue, at documentURI: URL) -> JSONValue? {
        guard let id = root.member(named: "$id")?.string,
              let canonical = try? resolve(id, base: documentURI),
              let anchor = try? resolve("#" + fragment, base: canonical)
        else { return nil }
        return anchors[anchor.absoluteString]
    }

    private func pointedSchema(in schema: JSONValue, at path: ArraySlice<String>) -> JSONValue? {
        guard let keyword = path.first else { return schema }
        guard let child = schema.member(named: keyword) else { return nil }
        let remaining = path.dropFirst()
        if SchemaSyntax.children.contains(keyword) { return pointedSchema(in: child, at: remaining) }
        guard let member = remaining.first else { return nil }
        if SchemaSyntax.maps.contains(keyword), let value = child.member(named: member) {
            return pointedSchema(in: value, at: remaining.dropFirst())
        }
        if SchemaSyntax.arrays.contains(keyword), let array = child.array, let index = Int(member),
           String(index) == member, array.indices.contains(index) {
            return pointedSchema(in: array[index], at: remaining.dropFirst())
        }
        return nil
    }
}
