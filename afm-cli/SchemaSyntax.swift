import Foundation
import OrderedCollections
import OrderedJSON

enum SchemaSyntax {
    static let maps = ["properties", "patternProperties", "$defs", "dependentSchemas", "definitions"]
    static let arrays = ["prefixItems", "allOf", "anyOf", "oneOf"]
    static let children = ["items", "contains", "additionalProperties", "propertyNames", "contentSchema",
                           "unevaluatedProperties", "unevaluatedItems", "not", "if", "then", "else"]

    // Draft 7's changed keywords require a dialect-specific evaluator. Admit only
    // the shared vocabulary so a legacy schema cannot silently lose a constraint.
    private static let draft7Keywords: Set<String> = [
        "$comment", "$id", "definitions", "type", "enum", "const",
        "title", "description", "default", "examples", "readOnly", "writeOnly", "format",
        "contentEncoding", "contentMediaType",
        "multipleOf", "minimum", "maximum", "exclusiveMinimum", "exclusiveMaximum",
        "minLength", "maxLength", "pattern", "minItems", "maxItems", "uniqueItems",
        "contains", "items", "minProperties", "maxProperties", "required",
        "properties", "patternProperties", "additionalProperties", "propertyNames",
        "allOf", "anyOf", "oneOf", "not", "if", "then", "else"
    ]
    private static let modelKeywords = draft7Keywords.union([
        "$schema", "$ref", "$dynamicRef", "$anchor", "$dynamicAnchor", "$defs",
        "prefixItems", "minContains", "maxContains", "dependentRequired", "dependentSchemas",
        "unevaluatedItems", "unevaluatedProperties", "contentSchema"
    ]).subtracting(["$comment", "examples", "default", "title", "readOnly", "writeOnly",
                    "contentEncoding", "contentMediaType", "format"])

    static func validateDraft7Subset(_ schema: JSONValue, atRoot: Bool = true) throws {
        guard let object = schema.object else { return }
        for (keyword, value) in object {
            if atRoot && keyword == "$schema" { continue }
            guard draft7Keywords.contains(keyword),
                  !(keyword == "items" && value.array != nil),
                  !(keyword == "$id" && value.string?.contains("#") == true)
            else {
                throw GenerationFailure.schema("Draft 7 keyword or form '\(keyword)' requires migration to Draft 2020-12.")
            }
            if maps.contains(keyword), let map = value.object {
                for child in map.values { try validateDraft7Subset(child, atRoot: false) }
            } else if arrays.contains(keyword) {
                for child in value.array ?? [] { try validateDraft7Subset(child, atRoot: false) }
            } else if children.contains(keyword) {
                try validateDraft7Subset(value, atRoot: false)
            }
        }
    }

    static func forModel(_ schema: JSONValue) -> JSONValue {
        guard var object = schema.object else { return schema }
        object = object.filter { modelKeywords.contains($0.key) }
        let description = modelDescription(for: schema)
        if !description.isEmpty { object["description"] = .string(description) }
        for keyword in maps {
            if let map = object[keyword]?.object {
                object[keyword] = .object(map.mapValues(forModel))
            }
        }
        for keyword in arrays {
            if let array = object[keyword]?.array { object[keyword] = .array(array.map(forModel)) }
        }
        for keyword in children {
            if let child = object[keyword] { object[keyword] = forModel(child) }
        }
        return .object(object)
    }

    static func modelDescription(for schema: JSONValue) -> String {
        var descriptions: [String] = []
        if let maximum = schema.member(named: "maxLength")?.integer {
            descriptions.append("Hard limit of \(maximum) Unicode code points. Prefer a brief phrase if the request allows.")
        }
        if let minimum = schema.member(named: "minLength")?.integer {
            descriptions.append("At least \(minimum) Unicode code points.")
        }
        if let description = schema.member(named: "description")?.string {
            descriptions.append(shortDescription(description))
        }
        return descriptions.joined(separator: " ")
    }

    static func shortDescription(_ description: String) -> String {
        let prefix = description.utf8.prefix(256)
        for trailingBytes in 0...3 {
            if let text = String(bytes: prefix.dropLast(trailingBytes), encoding: .utf8) { return text }
        }
        return ""
    }
}
