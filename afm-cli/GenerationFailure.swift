import Foundation

enum GenerationFailure: Error, LocalizedError, Equatable {
    case invalidOptions(String)
    case schema(String)
    case invalidOutput(String)
    case timeout
    case contextOverflow

    var errorDescription: String? {
        switch self {
        case .invalidOptions(let message), .schema(let message), .invalidOutput(let message): return message
        case .timeout: return "Generation deadline exceeded. No output or conversation changes were committed."
        case .contextOverflow: return "Context window exceeded. Shorten the prompt, schema, or conversation."
        }
    }
}
