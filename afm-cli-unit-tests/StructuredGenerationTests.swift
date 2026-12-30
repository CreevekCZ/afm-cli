import Foundation
import Testing
import JSONSchema
import OrderedJSON
import OrderedCollections
#if SWIFT_PACKAGE
@testable import afm_cli
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif

struct SchemaContractTests {
    @Test(arguments: [
        (#"{"type":"string","maxLength":1}"#, #""e\u0301""#, false),
        (#"{"type":"string","maxLength":1}"#, #""😀""#, true),
        (#"{"multipleOf":0.3}"#, "1", false),
        (#"{"multipleOf":0.3}"#, "0.9", true),
        (#"{"maximum":9007199254740992}"#, "9007199254740993", false),
        (#"{"const":9007199254740993}"#, "9007199254740993", true),
        (#"{"type":"string","pattern":"^\\d+$"}"#, #""١""#, false),
        (#"{"type":"string","pattern":"^.$"}"#, #""😀""#, true),
        (#"{"format":"email"}"#, #""not an email""#, true),
        (#"{"required":["e\u0301"]}"#, #"{"é":1}"#, false),
        (#"{"properties":{"e\u0301":false}}"#, #"{"é":1}"#, true),
        (#"{"const":{"e\u0301":1}}"#, #"{"é":1}"#, false),
        (#"{"dependentRequired":{"é":["e\u0301"]}}"#, #"{"é":1}"#, false),
        (#"{"$vocabulary":{"https://json-schema.org/draft/2020-12/vocab/core":true},"type":"string"}"#, "42", false),
        (#"{"type":["string","null"]}"#, "null", true),
        (#"{"oneOf":[{"type":"number"},{"minimum":0}]}"#, "1", false),
        (#"{"if":{"type":"string"},"then":{"maxLength":2},"else":{"const":3}}"#, "3", true),
        (#"{"type":"object","properties":{"x":true},"unevaluatedProperties":false}"#, #"{"x":1,"y":2}"#, false),
        ("{}", "null", true), ("true", "[1,2]", true), ("false", "0", false)
    ].map { ($0.0, ($0.1, $0.2)) })
    func validation(_ fixture: (String, (String, Bool))) throws {
        let document = try SchemaDocument.load(fixture.0)
        #expect(((try? document.validatedOutput(fixture.1.0)) != nil) == fixture.1.1)
    }

    @Test func exactLengthBoundary() throws {
        let document = try SchemaDocument.load(#"{"type":"string","maxLength":200}"#)
        #expect(throws: GenerationFailure.self) { try document.validatedOutput(JSONValue.string(String(repeating: "a", count: 383)).serialized()) }
        #expect(try document.validatedOutput(JSONValue.string(String(repeating: "a", count: 200)).serialized()).count == 202)
    }

    @Test func nativeEnumIsEncoded() throws {
        #if canImport(FoundationModels)
        let document = try SchemaDocument.load(#"{"type":"object","properties":{"labels":{"type":"array","items":{"type":"string","enum":["security","policy"]}}},"required":["labels"],"additionalProperties":false}"#)
        let projection = try #require(JSONSchemaConverter.projection(document))
        let encoded = try JSONValue.parse(JSONEncoder().encode(projection))
        let values = encoded.object?["properties"]?.object?["labels"]?.object?["items"]?.object?["enum"]?.array
        #expect(values == [.string("security"), .string("policy")])
        #expect(throws: GenerationFailure.self) { try document.validatedOutput(#"{"labels":["security flaw"]}"#) }
        #endif
    }

    @Test func unsupportedChildFallsBackWithoutDroppingIt() throws {
        let document = try SchemaDocument.load(#"{"type":"object","properties":{"child":{"type":["string","null"]}},"required":["child"]}"#)
        #expect(JSONSchemaConverter.projection(document) == nil)
        #expect(try document.validatedOutput(#"{"child":null}"#) == #"{"child":null}"#)
    }

    @Test(arguments: [
        #"{"type":"object","minProperties":1,"additionalProperties":{"type":"string"}}"#,
        #"{"type":"object","properties":{"a":{"type":"string"}},"required":["a"],"minProperties":2}"#,
        #"{"type":"object","properties":{"a":{"type":"string"}},"required":["a","b"]}"#
    ])
    func openObjectsUsePlainJSON(_ input: String) throws {
        let document = try SchemaDocument.load(input)
        #expect(JSONSchemaConverter.projection(document) == nil)
        #expect(try document.validatedOutput(#"{"a":"one","b":"two"}"#) == #"{"a":"one","b":"two"}"#)
    }

    @Test(arguments: [
        (##"{"$defs":{"x":{"properties":{"x":true}}},"$ref":"#/$defs/x","additionalProperties":false}"##, #"{"x":1}"#, false),
        (##"{"$defs":{"x":{"properties":{"x":true}}},"$ref":"#/$defs/x","unevaluatedProperties":false}"##, #"{"x":1}"#, true),
        (##"{"$defs":{"x":{"properties":{"x":true}}},"$ref":"#/$defs/x","unevaluatedProperties":false}"##, #"{"x":1,"y":2}"#, false),
        (##"{"$defs":{"x":{"prefixItems":[true]}},"$ref":"#/$defs/x","items":false}"##, "[1]", false),
        (##"{"$defs":{"x":{"prefixItems":[true]}},"$ref":"#/$defs/x","unevaluatedItems":false}"##, "[1]", true),
        (##"{"$defs":{"x":{"prefixItems":[true]}},"$ref":"#/$defs/x","unevaluatedItems":false}"##, "[1,2]", false),
        (##"{"$defs":{"x":{"$dynamicAnchor":"x","patternProperties":{"^x":true}}},"$dynamicRef":"#x","additionalProperties":false}"##, #"{"x":1}"#, false),
        (##"{"$defs":{"x":{"contains":true}},"$ref":"#/$defs/x","minContains":2}"##, "[1]", true),
        (#"{"allOf":[{"contains":true}],"maxContains":0}"#, "[1]", true),
        (#"{"contains":{"const":1},"allOf":[{"contains":{"const":2}}],"maxContains":1}"#, "[1,2]", true),
        (#"{"anyOf":[{"properties":{"x":true}},{"properties":{"y":true}}],"unevaluatedProperties":false}"#, #"{"x":1,"y":2}"#, true),
        (#"{"anyOf":[{"properties":{"x":true}},{"properties":{"y":true},"required":["z"]}],"unevaluatedProperties":false}"#, #"{"x":1,"y":2}"#, false)
    ].map { ($0.0, ($0.1, $0.2)) })
    func adjacentAndUnevaluatedScopes(_ fixture: (String, (String, Bool))) throws {
        let document = try SchemaDocument.load(fixture.0)
        if fixture.1.1 {
            _ = try document.validatedOutput(fixture.1.0)
        } else {
            do {
                _ = try document.validatedOutput(fixture.1.0)
                Issue.record("A schema constraint was ignored")
            } catch GenerationFailure.invalidOutput {}
        }
    }

    @Test func recursiveSchemaAndNonProgressingLoop() throws {
        let document = try SchemaDocument.load(##"{"type":"object","properties":{"child":{"$ref":"#"}}}"##)
        #expect(try document.validatedOutput(#"{"child":{"child":{}}}"#) == #"{"child":{"child":{}}}"#)
        let loop = try SchemaDocument.load(##"{"not":{"$ref":"#"}}"##)
        #expect(throws: GenerationFailure.self) { try loop.validatedOutput("0") }
    }

    @Test func embeddedHTTPSIdentifierIsOffline() throws {
        let document = try SchemaDocument.load(#"{"$id":"https://example.test/root","$defs":{"answer":{"$id":"https://example.test/answer","const":42}},"$ref":"https://example.test/answer"}"#)
        #expect(try document.validatedOutput("42") == "42")
        #expect(throws: GenerationFailure.self) { try document.validatedOutput("41") }
    }

    @Test func emptyIdentifierFragmentsAreEquivalent() throws {
        for reference in ["https://example.test/answer", "https://example.test/answer#", "https://example.test/answer#value"] {
            let input = ##"{"$id":"https://example.test/root#","$defs":{"answer":{"$id":"answer#","$anchor":"value","const":42}},"$ref":"\##(reference)"}"##
            let document = try SchemaDocument.load(input)
            #expect(try document.validatedOutput("42") == "42")
            #expect(throws: GenerationFailure.self) { try document.validatedOutput("41") }
        }

        let legacy = ##"{"$schema":"http://json-schema.org/draft-07/schema#","$id":"https://example.test/legacy#","type":"string"}"##
        #expect(try SchemaDocument.load(legacy).validatedOutput(#""yes""#) == #""yes""#)
        for invalid in [##"{"$id":"https://example.test/root#named","type":"string"}"##,
                        ##"{"$schema":"http://json-schema.org/draft-07/schema#","$id":"https://example.test/root#named","type":"string"}"##] {
            #expect(throws: GenerationFailure.self) { try SchemaDocument.load(invalid) }
        }
    }

    @Test func localReferences() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try #"{"$ref":"child.json#/$defs/value"}"#.write(to: directory.appendingPathComponent("root.json"), atomically: true, encoding: .utf8)
        try #"{"$defs":{"value":{"enum":["yes","no"]}}}"#.write(to: directory.appendingPathComponent("child.json"), atomically: true, encoding: .utf8)
        let document = try SchemaDocument.load(directory.appendingPathComponent("root.json").path)
        #expect(try document.validatedOutput(#""yes""#) == #""yes""#)
        #expect(throws: GenerationFailure.self) { try document.validatedOutput(#""maybe""#) }
    }

    @Test func localResourceDiscoveryAndDynamicBookends() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.appendingPathComponent("root.json")
        let child = directory.appendingPathComponent("child.json")
        try #"{"$id":"https://example.test/catalog","type":"integer"}"#.write(to: child, atomically: true, encoding: .utf8)
        for refs in [["child.json", "https://example.test/catalog"], ["https://example.test/catalog", "child.json"]] {
            let value: JSONValue = ["allOf": .array(refs.map { ["$ref": .string($0)] })]
            try value.serialized().write(to: root, atomically: true, encoding: .utf8)
            let document = try SchemaDocument.load(root.path)
            #expect(try document.validatedOutput("42") == "42")
            #expect(throws: GenerationFailure.self) { try document.validatedOutput("null") }
        }
        try #"{"$dynamicAnchor":"kind","type":"string"}"#.write(to: child, atomically: true, encoding: .utf8)
        try ##"{"$defs":{"override":{"$dynamicAnchor":"kind","const":"x"}},"$dynamicRef":"child.json#kind"}"##.write(to: root, atomically: true, encoding: .utf8)
        let dynamic = try SchemaDocument.load(root.path)
        #expect(try dynamic.validatedOutput(#""x""#) == #""x""#)
        #expect(throws: GenerationFailure.self) { try dynamic.validatedOutput(#""y""#) }
        try #"{"$id":"https://example.test/child","$dynamicAnchor":"kind","type":"string"}"#.write(to: child, atomically: true, encoding: .utf8)
        try ##"{"$defs":{"override":{"$dynamicAnchor":"kind","const":"x"}},"$dynamicRef":"child.json#%6Bind"}"##.write(to: root, atomically: true, encoding: .utf8)
        let encoded = try SchemaDocument.load(root.path)
        #expect(try encoded.validatedOutput(#""x""#) == #""x""#)
        do {
            _ = try encoded.validatedOutput(#""y""#)
            Issue.record("The encoded anchor skipped its dynamic override")
        } catch GenerationFailure.invalidOutput {}
    }

    @Test func standardMetaSchemaAndContentSchemaCanBeReferenced() throws {
        let bundled = try SchemaDocument.load(#"{"$ref":"https://json-schema.org/draft/2020-12/schema"}"#)
        #expect(try bundled.validatedOutput(#"{"type":"string"}"#) == #"{"type":"string"}"#)
        #expect(throws: GenerationFailure.self) { try bundled.validatedOutput(#"{"type":"invalid"}"#) }
        let content = try SchemaDocument.load(##"{"contentSchema":{"const":42},"$ref":"#/contentSchema"}"##)
        #expect(try content.validatedOutput("42") == "42")
        #expect(throws: GenerationFailure.self) { try content.validatedOutput("41") }

        let extensionSchema = try SchemaDocument.load(#"{"$dynamicAnchor":"meta","$ref":"https://json-schema.org/draft/2020-12/schema","properties":{"forbidden":false}}"#)
        _ = try extensionSchema.validatedOutput(#"{"properties":{"x":{"type":"string"}}}"#)
        #expect(throws: GenerationFailure.self) {
            try extensionSchema.validatedOutput(#"{"properties":{"x":{"forbidden":true}}}"#)
        }
        for input in [##"{"contentSchema":{"$anchor":"answer","const":42},"$ref":"#answer"}"##,
                      ##"{"definitions":{"answer":{"$anchor":"answer","const":42}},"$ref":"#answer"}"##] {
            let document = try SchemaDocument.load(input)
            #expect(try document.validatedOutput("42") == "42")
        }
    }

    @Test func canonicalEmbeddedPointerResolvesWithinTheTargetResource() throws {
        let input = ##"{"$id":"https://example.test/root","$defs":{"r":{"$id":"child","$defs":{"r":{"const":1}}}},"$ref":"child#/$defs/r"}"##
        let document = try SchemaDocument.load(input)
        #expect(try document.validatedOutput("1") == "1")
        do {
            _ = try document.validatedOutput("2")
            Issue.record("The pointer selected the containing resource")
        } catch GenerationFailure.invalidOutput {}
        let escaped = try SchemaDocument.load(##"{"$defs":{"bad~2":{"const":1}},"$ref":"#/$defs/bad~02"}"##)
        #expect(try escaped.validatedOutput("1") == "1")
    }

    @Test func dynamicOverrideDoesNotReapplyRelativeIdentifier() throws {
        let input = ##"""
        {
          "$id":"https://example.test/root","$ref":"sub/outer",
          "$defs":{
            "outer":{"$id":"sub/outer","$dynamicAnchor":"k",
                     "properties":{"v":{"$ref":"rule"},"child":{"$dynamicRef":"target#k"}}},
            "target":{"$id":"sub/target","$dynamicAnchor":"k"},
            "rule":{"$id":"sub/rule","const":1},
            "decoy":{"$id":"sub/sub/rule","type":"integer"}
          }
        }
        """##
        let document = try SchemaDocument.load(input)
        _ = try document.validatedOutput(#"{"child":{"v":1}}"#)
        do {
            _ = try document.validatedOutput(#"{"child":{"v":2}}"#)
            Issue.record("A dynamic override resolved from the wrong base URI")
        } catch GenerationFailure.invalidOutput {}
    }

    @Test func relativeCanonicalExternalIdentifierRetainsRetrievalBase() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let childDirectory = directory.appendingPathComponent("sub")
        try FileManager.default.createDirectory(at: childDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.appendingPathComponent("root.json")
        let catalog = directory.appendingPathComponent("catalog.json")
        try #"{"const":1}"#.write(to: childDirectory.appendingPathComponent("value.json"), atomically: true, encoding: .utf8)
        try #"{"$id":"sub/child","$anchor":"item","$ref":"value.json"}"#.write(to: catalog, atomically: true, encoding: .utf8)
        for paths in [["sub/child#item", "catalog.json#item"], ["catalog.json#item", "sub/child#item"]] {
            let value: JSONValue = ["allOf": .array(paths.map { ["$ref": .string($0)] })]
            try value.serialized().write(to: root, atomically: true, encoding: .utf8)
            let document = try SchemaDocument.load(root.path)
            #expect(try document.validatedOutput("1") == "1")
            do {
                _ = try document.validatedOutput("2")
                Issue.record("An external reference used the wrong base URI")
            } catch GenerationFailure.invalidOutput {}
        }
    }

    @Test func legacySchemaFilesRetainNumericPrecisionAcrossEncodingsAndLinks() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("schema.json")
        let link = directory.appendingPathComponent("link.json")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "schema.json")
        let schema = ##"{"$schema":"http://json-schema.org/draft-07/schema#","const":9007199254740993}"##
        let encodings = [Data([0xEF, 0xBB, 0xBF]) + Data(schema.utf8),
                         try #require(schema.data(using: .utf16)), try #require(schema.data(using: .utf16BigEndian)),
                         try #require(schema.data(using: .utf32LittleEndian))]
        for encoded in encodings {
            try encoded.write(to: file)
            let document = try SchemaDocument.load(link.path)
            #expect(try document.validatedOutput("9007199254740993") == "9007199254740993")
            #expect(throws: GenerationFailure.self) { try document.validatedOutput("9007199254740992") }
        }
        let current = try SchemaDocument.load(##"{"$schema":"https://json-schema.org/draft/2020-12/schema#","type":"boolean"}"##)
        #expect(try current.validatedOutput("true") == "true")
    }

    @Test(arguments: [
        #"{"type":"string","pattern":"["}"#,
        #"{"patternProperties":{"[":true}}"#,
        ##"{"properties":{"optional":{"$ref":"#/$defs/missing"}}}"##,
        #"{"$ref":"https://example.test/not-loaded"}"#,
        #"{"maxLength":-1}"#,
        ##"{"$schema":"http://json-schema.org/draft-07/schema#","items":[{"type":"string"}]}"##,
        ##"{"$schema":"http://json-schema.org/draft-07/schema#","$ref":"#/definitions/x","definitions":{"x":true}}"##,
        ##"{"examples":[{"properties":{"x":7}}],"$ref":"#/examples/0"}"##,
        ##"{"$defs":{"bad~2":true},"$ref":"#/$defs/bad~2"}"##,
        ##"{"$ref":"#%FF"}"##,
        #"{"$defs":{"x":{"$id":"https://json-schema.org/draft/2020-12/schema","const":false}}}"#,
        #"{"type":"string",""#
    ])
    func invalidSchemaFailsBeforeGeneration(_ schema: String) {
        #expect(throws: Error.self) { try SchemaDocument.load(schema) }
    }

    @Test func acceptsOnlyOneJSONValue() throws {
        let document = try SchemaDocument.load("true")
        #expect(try document.validatedOutput("```json\n42\n```") == "42")
        for invalid in ["42 43", "text\n42", "```json\n42\n```\ntrailing", "{\"a\":"] {
            #expect(throws: GenerationFailure.self) { try document.validatedOutput(invalid) }
        }
        #expect(throws: GenerationFailure.self) { try document.validatedOutput(#"{"é":1,"e\u0301":2}"#) }
        #expect(throws: GenerationFailure.invalidOutput("Response exceeds 1 MiB.")) {
            try document.validatedOutput(String(repeating: " ", count: 1_048_576) + "1")
        }
    }
}

private actor ModelStub {
    var replies: [Result<String, GenerationFailure>]
    var prompts: [String] = []
    init(_ replies: [Result<String, GenerationFailure>]) { self.replies = replies }
    func respond(_ prompt: String) throws -> String {
        prompts.append(prompt)
        return try replies.removeFirst().get()
    }
}

struct GenerationLifecycleTests {
    @Test func largeAnnotationsStayOutOfGenerationPrompts() async throws {
        let description = String(repeating: "metadata ", count: 5_000)
        let raw: JSONValue = ["type": "object", "properties": ["description": ["const": "required content"]],
                              "$comment": .string(description), "description": .string(description), "x-meta": .string(description)]
        let document = try SchemaDocument.load(raw.serialized())
        let plain = try document.instructions()
        #expect(plain.utf8.count < 1_000)
        #expect(plain.contains(#""const":"required content""#))
        let stub = ModelStub([.success(#"{"description":"required content"}"#)])
        let engine = GenerationEngine(timeout: 1, schema: document) { try await stub.respond($0) }
        _ = try await engine.generate(prompt: "Keep this prompt unchanged.")
        let prompt = try #require(await stub.prompts.first)
        #expect(prompt.hasPrefix("Keep this prompt unchanged."))
        #expect(prompt.utf8.count < 1_000)
        #expect(prompt.contains(#""const":"required content""#))
    }

    @Test func repairsWithOriginalConstraintsAndCandidate() async throws {
        let stub = ModelStub([.success(#""too long""#), .success(#""ok""#)])
        let engine = GenerationEngine(timeout: 1, schema: try SchemaDocument.load(#"{"type":"string","maxLength":2}"#)) { try await stub.respond($0) }
        #expect(try await engine.generate(prompt: "Summarize") == #""ok""#)
        let prompts = await stub.prompts
        #expect(prompts.count == 2)
        #expect(prompts[0].contains("maxLength"))
        #expect(prompts[1].contains("too long"))
        #expect(prompts[1].contains("Summarize"))
    }

    @Test func overflowSharesTheThreeCallBudget() async throws {
        let stub = ModelStub([.failure(.contextOverflow), .success("bad"), .success("bad")])
        let engine = GenerationEngine(timeout: 1, schema: try SchemaDocument.load("true")) { try await stub.respond($0) }
        await #expect(throws: GenerationFailure.self) { try await engine.generate(prompt: "history", overflowPrompt: "short") }
        #expect(await stub.prompts.count == 3)
    }

    @Test func terminalErrorsAreNotRetried() async throws {
        let stub = ModelStub([.failure(.schema("refusal sentinel"))])
        let engine = GenerationEngine(timeout: 1, schema: nil) { try await stub.respond($0) }
        await #expect(throws: GenerationFailure.self) { try await engine.generate(prompt: "hello") }
        #expect(await stub.prompts.count == 1)
    }

    @Test func deadlineDoesNotWaitForCancellation() async throws {
        let start = ContinuousClock.now
        let result: String? = try? await GenerationDeadline.run(seconds: 0.02) {
            // Deliberately cancellation-unaware continuation, then a late result.
            await withCheckedContinuation { continuation in
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { continuation.resume() }
            }
            return "late"
        }
        #expect(result == nil)
        #expect(start.duration(to: .now) < .milliseconds(150))
        try await Task.sleep(for: .milliseconds(250)) // Exposes double-resume bugs.
    }

    @Test func callerCancellationWinsBeforeAndDuringSetup() async {
        for _ in 0..<20 {
            let task = Task {
                try await GenerationDeadline.run(seconds: 30) {
                    try await Task.sleep(for: .seconds(30))
                    return "unexpected"
                }
            }
            task.cancel()
            await #expect(throws: CancellationError.self) { try await task.value }
        }
    }

    @Test func timeoutIsTerminalAndFalseSchemaSkipsTheModel() async throws {
        let stub = ModelStub([.failure(.timeout)])
        let engine = GenerationEngine(timeout: 1, schema: nil) { try await stub.respond($0) }
        await #expect(throws: GenerationFailure.timeout) { try await engine.generate(prompt: "hello") }
        #expect(await stub.prompts.count == 1)
        let impossible = GenerationEngine(timeout: 1, schema: try SchemaDocument.load("false")) { try await stub.respond($0) }
        await #expect(throws: GenerationFailure.self) { try await impossible.generate(prompt: "hello") }
        #expect(await stub.prompts.count == 1)
    }

    @Test(arguments: [["--schema"], ["--schema", "--prompt", "hello"], ["--timeout", "-1"], ["--timeout=0"], ["--timeout=3601"], ["--timeout=nope"], ["--json-schema="]])
    func malformedOptionsCannotDisableSafety(_ arguments: [String]) throws {
        let parsed = try #require(ArgumentParser.parse(arguments))
        #expect(throws: GenerationFailure.self) { try GenerationOptions(parsed) }
    }
}
