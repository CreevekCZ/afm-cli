// Compile alongside afm-cli/GenerationDeadline.swift and GenerationFailure.swift.
// This executable deliberately uses a backend that ignores cancellation forever.
import Foundation
import Darwin

@main
struct DeadlineHarness {
    static func main() async {
        do {
            let value: String = try await GenerationDeadline.run(seconds: 0.1) {
                await withUnsafeContinuation { (_: UnsafeContinuation<String, Never>) in }
            }
            print(value) // Must never be reached.
            exit(0)
        } catch {
            exit((error as? GenerationFailure) == .timeout ? 124 : 1)
        }
    }
}
