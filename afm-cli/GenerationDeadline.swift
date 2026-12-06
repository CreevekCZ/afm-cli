import Foundation
import Synchronization

/// A one-shot handoff, independent of cooperative task cancellation. The model task
/// must only return a value: stdout and persistence belong exclusively to its caller.
enum GenerationDeadline {
    private final class Handoff<Value: Sendable>: Sendable {
        struct State {
            var continuation: CheckedContinuation<Value, Error>?
            var task: Task<Void, Never>?
            var completed = false
            var earlyError: Error?
        }
        let state = Mutex(State())

        func attach(_ continuation: CheckedContinuation<Value, Error>) -> Bool {
            let error = state.withLock { state -> Error? in
                guard !state.completed else { return state.earlyError ?? CancellationError() }
                state.continuation = continuation
                return nil
            }
            if let error { continuation.resume(throwing: error) }
            return error == nil
        }

        func attach(_ task: Task<Void, Never>) {
            let finished = state.withLock { state in
                guard !state.completed else { return true }
                state.task = task
                return false
            }
            if finished { task.cancel() }
        }

        func finish(_ result: Result<Value, Error>) {
            let old = state.withLock { state in
                let old = state
                guard !state.completed else { return State() }
                state.completed = true
                if state.continuation == nil, case .failure(let error) = result { state.earlyError = error }
                state.continuation = nil
                state.task = nil
                return old
            }
            old.task?.cancel()
            old.continuation?.resume(with: result)
        }
    }

    static func run<Value: Sendable>(
        seconds: TimeInterval,
        operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        let handoff = Handoff<Value>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard handoff.attach(continuation) else { return }
                let timer = DispatchWorkItem { handoff.finish(.failure(GenerationFailure.timeout)) }
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + seconds, execute: timer)
                // Intentionally unstructured: a task group would wait for an uncooperative loser.
                // No main-actor inheritance; only Sendable inputs and a synchronized handoff cross tasks.
                let task = Task.detached {
                    do {
                        try Task.checkCancellation()
                        handoff.finish(.success(try await operation()))
                    } catch { handoff.finish(.failure(error)) }
                    timer.cancel()
                }
                handoff.attach(task)
            }
        } onCancel: {
            handoff.finish(.failure(CancellationError()))
        }
    }
}
