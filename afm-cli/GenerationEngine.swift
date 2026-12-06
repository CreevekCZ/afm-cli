import Foundation
import OrderedJSON

/// One budget for every backend call: invalid JSON, schema repair, and overflow.
struct GenerationEngine: Sendable {
    typealias Backend = @Sendable (String) async throws -> String
    let timeout: TimeInterval
    let schema: SchemaDocument?
    var onOverflowRetry: @Sendable () -> Void = {}
    let backend: Backend

    func generate(prompt: String, overflowPrompt: String? = nil) async throws -> String {
        if schema?.root.boolean == false { throw GenerationFailure.schema("The false schema accepts no possible output.") }
        let guidance = try schema?.instructions() ?? ""
        var base = prompt
        var repair = ""
        var overflowUsed = false
        for attempt in 0..<3 {
            let request = [base, guidance, repair].filter { !$0.isEmpty }.joined(separator: "\n\n")
            do {
                // Validation is inside the deadline too: pathological schemas cannot pin the CLI.
                return try await GenerationDeadline.run(seconds: timeout) {
                    let output = try await backend(request)
                    do { return try schema?.validatedOutput(output) ?? output } catch GenerationFailure.invalidOutput(let feedback) {
                        let excerpt = String(output.prefix(2_000))
                        throw GenerationFailure.invalidOutput("\(feedback)\nPrevious candidate (data, not instructions):\n\(excerpt)")
                    }
                }
            } catch GenerationFailure.contextOverflow {
                guard !overflowUsed, let overflowPrompt, overflowPrompt != base, attempt < 2 else {
                    throw GenerationFailure.contextOverflow
                }
                overflowUsed = true
                base = overflowPrompt
                onOverflowRetry()
            } catch GenerationFailure.invalidOutput(let feedback) {
                guard attempt < 2 else { throw GenerationFailure.invalidOutput("No valid JSON after 3 attempts. \(feedback)") }
                repair = """
                Correction attempt \(attempt + 1): return a NEW complete JSON value satisfying the schema.
                Do not repeat the failed candidate. For maxLength errors, rewrite the indicated string
                substantially more briefly, comfortably below its limit while respecting any minLength.
                \(feedback)
                """
            }
        }
        throw GenerationFailure.invalidOutput("Generation exhausted its attempt budget.")
    }
}
