//
//  JSONSchemaConverter.swift
//  afm-cli
//
//  Created by Claude on 14.03.2026.
//

import Foundation
import JSONSchema
import OrderedJSON
import OrderedCollections
#if canImport(AppleFoundationModels)
    import AppleFoundationModels
#elseif canImport(FoundationModels)
    import FoundationModels
#endif

#if canImport(AppleFoundationModels) || canImport(FoundationModels)

    // MARK: - JSONSchemaError

    enum JSONSchemaError: Error, LocalizedError {
        case invalidJSON(String)
        case missingTypeField
        case unsupportedType(String)
        case missingItems
        case fileNotFound(String)
        case fileReadError(String, Error)

        var errorDescription: String? {
            switch self {
            case let .invalidJSON(input):
                return "The value '\(input)' is neither valid JSON nor a readable file path."
            case .missingTypeField:
                return "Schema is missing the required \"type\" field. Composition keywords (allOf, anyOf, oneOf, $ref) are not supported."
            case let .unsupportedType(type):
                return "Schema type \"\(type)\" is not supported. Supported types: string, integer, number, boolean, object, array."
            case .missingItems:
                return "Array schema is missing the required \"items\" field."
            case let .fileNotFound(path):
                return "Schema file not found: \(path)"
            case let .fileReadError(path, error):
                return "Failed to read schema file '\(path)': \(error.localizedDescription)"
            }
        }
    }

    // MARK: - SchemaResolver

    enum SchemaResolver {
        /// Resolves a schema string to a JSON dictionary.
        /// Tries inline JSON first; falls back to treating the string as a file path.
        static func resolve(from input: String) throws -> [String: Any] {
            let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)

            // Try inline JSON first
            if let data = trimmed.data(using: .utf8),
               let parsed = try? JSONSerialization.jsonObject(with: data),
               let dict = parsed as? [String: Any]
            {
                return dict
            }

            // Fall back to file path
            guard FileManager.default.fileExists(atPath: trimmed) else {
                throw JSONSchemaError.fileNotFound(trimmed)
            }

            let data: Data
            do {
                data = try Data(contentsOf: URL(fileURLWithPath: trimmed))
            } catch {
                throw JSONSchemaError.fileReadError(trimmed, error)
            }

            guard let parsed = try? JSONSerialization.jsonObject(with: data),
                  let dict = parsed as? [String: Any]
            else {
                throw JSONSchemaError.fileReadError(trimmed, NSError(
                    domain: "JSONSchemaConverter",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "File does not contain valid JSON object"]
                ))
            }

            return dict
        }
    }

    // MARK: - JSONSchemaConverter

    enum JSONSchemaConverter {
        /// Recursively converts a JSON Schema dictionary to a DynamicGenerationSchema.
        static func convert(_ schema: [String: Any]) throws -> DynamicGenerationSchema {
            let data = try JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys])
            return try convertRaw(JSONValue.parse(data), name: "Output")
        }

        static func projection(_ document: SchemaDocument) -> GenerationSchema? {
            guard let root = try? convertRaw(document.root, name: "Output") else { return nil }
            return try? GenerationSchema(root: root, dependencies: [])
        }

        private static func convertRaw(_ raw: JSONValue, name: String) throws -> DynamicGenerationSchema {
            guard let schema = raw.object else { throw JSONSchemaError.missingTypeField }
            // Composition and open-ended shapes use validated plain-JSON generation.
            // Never drop a child to manufacture a narrower, incomplete object schema.
            let structural = ["$ref", "$dynamicRef", "allOf", "anyOf", "oneOf", "if", "then", "else", "dependentSchemas",
                              "dependentRequired", "patternProperties", "propertyNames", "unevaluatedProperties", "prefixItems"]
            guard structural.allSatisfy({ schema[$0] == nil }) else { throw JSONSchemaError.missingTypeField }
            guard let typeValue = schema["type"]?.string else {
                throw JSONSchemaError.missingTypeField
            }

            switch typeValue {
            case "string":
                if let values = schema["enum"]?.array {
                    let choices = values.compactMap(\.string)
                    guard !choices.isEmpty, choices.count == values.count else { throw JSONSchemaError.unsupportedType("mixed enum") }
                    return DynamicGenerationSchema(type: String.self, guides: [.anyOf(choices)])
                }
                if let constant = schema["const"]?.string {
                    return DynamicGenerationSchema(type: String.self, guides: [.constant(constant)])
                }
                return DynamicGenerationSchema(type: String.self)

            case "integer":
                var guides: [GenerationGuide<Int>] = []
                if let bound = schema["minimum"]?.integer { guides.append(.minimum(bound)) }
                if let bound = schema["maximum"]?.integer { guides.append(.maximum(bound)) }
                return DynamicGenerationSchema(type: Int.self, guides: guides)

            case "number":
                return DynamicGenerationSchema(type: Double.self)

            case "boolean":
                return DynamicGenerationSchema(type: Bool.self)

            case "array":
                guard let itemsDict = schema["items"] else {
                    throw JSONSchemaError.missingItems
                }
                let itemSchema = try convertRaw(itemsDict, name: name + "_Item")
                let minElements = schema["minItems"]?.integer
                let maxElements = schema["maxItems"]?.integer
                return DynamicGenerationSchema(
                    arrayOf: itemSchema,
                    minimumElements: minElements,
                    maximumElements: maxElements
                )

            case "object":
                return try convertObject(schema, name: name)

            default:
                throw JSONSchemaError.unsupportedType(typeValue)
            }
        }

        private static func convertObject(_ schema: OrderedDictionary<String, JSONValue>, name: String) throws -> DynamicGenerationSchema {
            let declared = schema["properties"]?.object ?? [:]
            let required = schema["required"]?.array?.compactMap(\.string) ?? []
            // Apple closes every object. Project only when the source already
            // excludes arbitrary keys, including via an absolute property cap.
            guard required.allSatisfy({ schema["properties"]?.member(named: $0) != nil }),
                  schema["additionalProperties"]?.boolean == false ||
                  (schema["maxProperties"]?.integer ?? Int.max) <= required.count
            else { throw JSONSchemaError.unsupportedType("open object") }
            let properties = try declared.enumerated().map { index, property in
                let (key, value) = property
                return DynamicGenerationSchema.Property(
                    name: key,
                    description: SchemaSyntax.modelDescription(for: value),
                    schema: try convertRaw(value, name: name + "_\(index)"),
                    isOptional: !required.contains { $0.unicodeScalars.elementsEqual(key.unicodeScalars) }
                )
            }
            let description = schema["description"]?.string.map(SchemaSyntax.shortDescription)
            return DynamicGenerationSchema(name: name, description: description, properties: properties)
        }

        static func validateForGenerationSchema(_ schema: DynamicGenerationSchema) throws {
            _ = try GenerationSchema(root: schema, dependencies: [])
        }
    }

#endif
