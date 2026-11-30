import SwiftTLA
import SwiftTLAMacros

@TLAModel
public struct Recorder {
    enum Step: String, CaseIterable { case cancel, finished, ambiguous }

    static var spec: TLASpec {
        #spec(effects: DeviceEffectsRequests.self) { scope, effects in
            let attempt = scope.sharedVar(initial: 7)
            Do(Step.cancel, when: attempt == 7) {
                effects.stopWriter(attempt: attempt)
                attempt.set(8)
                effects.stopWriter(attempt: attempt)
                effects.mark(name: "finished", enabled: true)
            }
            Do(Step.finished, when: attempt == 8) { effects.flush() }
            Do(Step.ambiguous) {
                Either {
                    effects.flush()
                } or: {
                    effects.stopWriter(attempt: attempt)
                }
            }
        }
    }
}

@MainActor
final class Driver: DeviceEffects {
    var received: [DeviceEffectsRequests.Request] = []
    func stopWriter(attempt: Int) { received.append(.stopWriter(attempt: attempt)) }
    func mark(name: String, enabled: Bool) { received.append(.mark(name: name, enabled: enabled)) }
    func flush() { received.append(.flush) }
}

enum ContractError: Error { case failed }

@MainActor
func exercise() async throws {
    let driver = Driver()
    var callback: (@Sendable (Recorder.Action) async throws -> Void)?
    let session = try Recorder.makeMachine().live { send in
        callback = send
        return driver
    }
    guard try session.machine.isEnabled(.cancel), driver.received.isEmpty else { throw ContractError.failed }
    do {
        try session.send(.ambiguous)
        throw ContractError.failed
    } catch GeneratedMachineError.ambiguousAction {}
    guard driver.received.isEmpty else { throw ContractError.failed }
    try session.send(.cancel)
    let expected: [DeviceEffectsRequests.Request] = [.stopWriter(attempt: 7), .stopWriter(attempt: 8),
                                                     .mark(name: "finished", enabled: true)]
    guard session.machine.state.attempt == 8, driver.received == expected else { throw ContractError.failed }
    do {
        try session.send(.cancel)
        throw ContractError.failed
    } catch GeneratedMachineError.noMatchingSuccessor {}
    guard let callback else { throw ContractError.failed }
    try await callback(.finished)
    guard driver.received == expected + [.flush] else { throw ContractError.failed }
}
try await exercise()
