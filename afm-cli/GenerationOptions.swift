import Foundation

struct GenerationOptions {
    let timeout: TimeInterval

    init(_ parsed: ParsedCommand) throws {
        let valued = ["schema", "json-schema", "timeout", "prompt", "p", "file", "f", "conversation", "c", "system-prompt", "pre-prompt", "s"]
        for name in valued {
            let allowsEmpty = ["system-prompt", "pre-prompt", "s"].contains(name)
            if parsed.flags.contains(name) || (!allowsEmpty && parsed.options[name]?.isEmpty == true) {
                throw GenerationFailure.invalidOptions("Option --\(name) requires a nonempty value.")
            }
        }
        if let value = parsed.options["timeout"] {
            guard let seconds = Int(value), (1...3_600).contains(seconds) else {
                throw GenerationFailure.invalidOptions("--timeout must be an integer from 1 to 3600 seconds.")
            }
            timeout = TimeInterval(seconds)
        } else { timeout = 60 }
    }
}
