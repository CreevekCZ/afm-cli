/// A private-to-the-package validation tree used by the builder to select branches
/// without revalidating detached schemas in a different reference or format context.
package struct SchemaEvaluation: Sendable {
  package let schema: JSONValue
  package let instance: JSONValue
  package let result: ValidationResult
  package let children: [SchemaEvaluation]
  package let reference: String?

  @TaskLocal package static var referenceKeyword: String?
  @TaskLocal private static var recorder: Recorder?
  @TaskLocal private static var depth = 0
  private struct Frame: Sendable, Equatable {
    let document: String
    let location: JSONPointer
    let instance: JSONValue
  }
  @TaskLocal private static var activeFrames: [Frame] = []

  static func withoutRecording<Result>(_ operation: () -> Result) -> Result {
    $recorder.withValue(nil) {
      $referenceKeyword.withValue(nil, operation: operation)
    }
  }

  private final class Recorder: Sendable {
    let evaluations = LockIsolated<[SchemaEvaluation]>([])
  }

  package func child(
    schemaTokens: [String],
    instanceTokens: [String] = [],
    instance: JSONValue,
    schema: JSONValue? = nil
  ) -> SchemaEvaluation? {
    let schemaLocation = result.keywordLocation.appending(pointer: .init(tokens: schemaTokens))
    let instanceLocation = result.instanceLocation.appending(pointer: .init(tokens: instanceTokens))
    return children.first {
      $0.reference == nil
        && $0.result.keywordLocation == schemaLocation
        && $0.result.instanceLocation == instanceLocation
        && $0.instance == instance
        && (schema == nil || $0.schema == schema)
    }
  }

  static func record(
    _ schema: Schema,
    instance: JSONValue,
    validate: () -> ValidationResult
  ) -> ValidationResult {
    let frame = Frame(document: schema.documentURL.absoluteString, location: schema.location, instance: instance)
    guard depth < 256, !activeFrames.contains(frame) else {
      let error = ValidationError(keyword: "$ref", message: "Schema evaluation nesting exceeds 256 (possible non-progressing recursion).",
        keywordLocation: schema.location, instanceLocation: .init())
      return ValidationResult(valid: false, keywordLocation: schema.location, instanceLocation: .init(),
        errors: [error], evaluationErrors: [error])
    }
    return $depth.withValue(depth + 1) {
      $activeFrames.withValue(activeFrames + [frame]) {
        recordUnbounded(schema, instance: instance, validate: validate)
      }
    }
  }

  private static func recordUnbounded(
    _ schema: Schema,
    instance: JSONValue,
    validate: () -> ValidationResult
  ) -> ValidationResult {
    guard let recorder else { return validate() }
    let children = Recorder()
    let reference = referenceKeyword
    let result = $recorder.withValue(children) {
      $referenceKeyword.withValue(nil, operation: validate)
    }
    let evaluation = SchemaEvaluation(
      schema: schema.rawSchema,
      instance: instance,
      result: result,
      children: children.evaluations.withLock { $0 },
      reference: reference
    )
    recorder.evaluations.withLock { $0.append(evaluation) }
    return result
  }

  static func capture(_ schema: Schema, instance: JSONValue) -> SchemaEvaluation {
    let recorder = Recorder()
    let result = $recorder.withValue(recorder) {
      $referenceKeyword.withValue(nil) {
        Context.withFreshEvaluation { schema.schema.validate(instance, at: .init()) }
      }
    }
    return SchemaEvaluation(
      schema: schema.rawSchema,
      instance: instance,
      result: result,
      children: recorder.evaluations.withLock { $0 },
      reference: nil
    )
  }
}

extension Schema {
  package func evaluate(_ instance: JSONValue) -> SchemaEvaluation {
    SchemaEvaluation.capture(self, instance: instance)
  }
}
