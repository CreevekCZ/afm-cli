import Foundation
import Testing

@testable import JSONSchema

struct VocabularyIntegrationTests {
  @Test func testRealWorldVocabularyScenario() throws {
    // Test a schema that mimics the official JSON Schema meta-schema
    let metaSchemaLike = """
      {
          "$schema": "https://json-schema.org/draft/2020-12/schema",
          "$id": "https://example.com/my-schema",
          "$vocabulary": {
              "https://json-schema.org/draft/2020-12/vocab/core": true,
              "https://json-schema.org/draft/2020-12/vocab/applicator": true,
              "https://json-schema.org/draft/2020-12/vocab/validation": true,
              "https://json-schema.org/draft/2020-12/vocab/meta-data": true,
              "https://json-schema.org/draft/2020-12/vocab/format-annotation": true,
              "https://json-schema.org/draft/2020-12/vocab/content": true,
              "https://json-schema.org/draft/2020-12/vocab/unevaluated": true
          },
          "type": "object",
          "properties": {
              "name": { "type": "string" },
              "age": { "type": "number", "minimum": 0 }
          },
          "required": ["name"]
      }
      """

    let jsonData = metaSchemaLike.data(using: .utf8)!
    let rawSchema = try JSONDecoder().decode(JSONValue.self, from: jsonData)

    // Should successfully create the schema
    let schema = try Schema(rawSchema: rawSchema, context: .init(dialect: .draft2020_12))

    // Test validation with the schema
    let validInstance = JSONValue.object([
      "name": .string("John"),
      "age": .number(30),
    ])

    let result = schema.validate(validInstance)
    #expect(result.isValid)

    // Test with invalid instance
    let invalidInstance = JSONValue.object([
      "age": .number(-5)  // Missing required "name", invalid age
    ])

    let invalidResult = schema.validate(invalidInstance)
    #expect(!invalidResult.isValid)
  }

  @Test func testSchemaWithoutValidationVocabulary() throws {
    // Core 8.1.2: own $vocabulary is ignored when processing an ordinary schema.
    // Its selected Draft 2020-12 dialect still includes validation assertions.
    let schemaWithoutValidationVocab = """
      {
          "$schema": "https://json-schema.org/draft/2020-12/schema",
          "$vocabulary": {
              "https://json-schema.org/draft/2020-12/vocab/core": true,
              "https://json-schema.org/draft/2020-12/vocab/applicator": true,
              "https://json-schema.org/draft/2020-12/vocab/meta-data": true
          },
          "type": "object",
          "properties": {
              "name": { "type": "string" },
              "age": { "type": "number", "minimum": 0 }
          },
          "required": ["name"]
      }
      """

    let jsonData = schemaWithoutValidationVocab.data(using: .utf8)!
    let rawSchema = try JSONDecoder().decode(JSONValue.self, from: jsonData)

    // Should successfully create the schema
    let schema = try Schema(rawSchema: rawSchema, context: .init(dialect: .draft2020_12))

    // Omitting validation from this declaration cannot disable minimum.
    let instanceWithNegative = JSONValue.object([
      "name": .string("John"),
      "age": .number(-5),
    ])

    let result = schema.validate(instanceWithNegative)
    #expect(
      !result.isValid,
      "The selected dialect still enforces minimum"
    )

    // The selected dialect must also continue enforcing type.
    let instanceWithWrongType = JSONValue.object([
      "name": .string("John"),
      "age": .string("not a number"),
    ])

    let typeResult = schema.validate(instanceWithWrongType)
    #expect(
      !typeResult.isValid,
      "The selected dialect still enforces type"
    )
  }
}
