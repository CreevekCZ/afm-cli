# Vendored validator

Source: https://github.com/ajevans99/swift-json-schema, v0.14.0,
commit 88abaf2e821f55f7c3c04eb53385b3c0dd2fbf8f (MIT; see LICENSE).
Only OrderedJSON, JSONSchema, and JSONSchemaTests are included.
Conformance fixtures: 7ab81c077a6ff1bcf8d3c35b7209e1b402d465de.

Local changes: validation-only manifest; swift-collections pinned to 1.1.0;
Unicode-scalar string lengths; JavaScriptCore ECMA-262 Unicode regex matching.
Regex contexts are invocation-local. afm-cli preflights patterns and references.
Meta-schemas are embedded in Swift source so CLI distribution needs no resource bundle.
The Draft 2020-12 JSON Schema Specification Authors' meta-schemas are from the
[Draft 2020-12 specification](https://github.com/json-schema-org/json-schema-spec/tree/draft-bhutton-json-schema-01).
Their BSD notice is in `../JSONSchemaSpec-LICENSE.txt`.
Evaluation detects repeated schema/instance pairs and limits nesting to 256;
these yield an incomplete-evaluation error (never a negatable validation mismatch).
A schema's own $vocabulary cannot disable assertions from its selected dialect.
The upstream VocabularyIntegrationTests expectation is corrected accordingly
(JSON Schema Core 8.1.2, https://json-schema.org/draft/2020-12/json-schema-core#name-the-vocabulary-keyword).
Unresolved references and regex compilation failures are incomplete evaluations;
`not`/`anyOf` cannot turn them into a successful validation.
Property membership and object equality use exact Unicode scalar comparison.
The parser rejects distinct canonically equivalent keys in one object because
the upstream OrderedDictionary<String, ...> cannot represent both losslessly.
Adjacent applicator and contains-count assertions consume only local annotations.
Unevaluated keywords also see matching referenced and composed subschemas.
Reference resolution distinguishes resource-relative JSON Pointers from
document-relative anchor locations, and retains dynamic scope for bundled
meta-schemas and first-time external targets. Identifiers with an empty
fragment are registered under the same URI as fragmentless identifiers.

Qualification: `swift test --package-path Vendor/swift-json-schema` and root `swift test`.
