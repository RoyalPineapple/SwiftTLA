import SwiftTLA
import SwiftTLAMacros

@TLAModel
public enum Recorder {
    public struct State { public var attempt = 7 }
    public enum Action: String, CaseIterable, Sendable { case cancel, finished, ambiguous }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, effects: DeviceEffects.self) { state, effects in
            Do(Action.cancel, when: state.attempt == 7) {
                effects.stopWriter(attempt: state.attempt)
                state.attempt.set(8)
                effects.stopWriter(attempt: state.attempt)
                effects.mark(name: "finished", enabled: true)
            }
            Do(Action.finished, when: state.attempt == 8) { effects.flush() }
            Do(Action.ambiguous) {
                Either {
                    effects.flush()
                } or: {
                    effects.stopWriter(attempt: state.attempt)
                }
            }
        }
    }
}

@TLAModel
public enum CommandRecorder {
    public struct State { public var attempt = 7 }
    public enum Action: String, CaseIterable, Sendable { case cancel, finished }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, effects: DeviceCommand.self) { state, effects in
            Do(Action.cancel, when: state.attempt == 7) {
                effects.stopWriter(attempt: state.attempt)
                state.attempt.set(8)
                effects.mark(name: "finished", enabled: true)
            }
            Do(Action.finished, when: state.attempt == 8) { effects.flush() }
        }
    }
}

@MainActor
final class Driver: DeviceEffects {
    var received: [DeviceCommand] = []
    func stopWriter(attempt: Int) { received.append(.stopWriter(attempt: attempt)) }
    func mark(name: String, enabled: Bool) { received.append(.mark(name: name, enabled: enabled)) }
    func flush() { received.append(.flush) }
}

enum ContractError: Error { case failed }

// Type-check the public contract from a client that knows only the model.
func checkTypes<M: ModelDefinition>(_ model: M.Type, _ machine: M.Machine, action: M.Action,
                                    configuration: M.Configuration, effects: M.Effects.Type) throws -> M.State {
    _ = try machine.formalCall(for: action)
    return machine.state
}

@MainActor
func exercise() async throws {
    let driver = Driver()
    var callback: (@Sendable (Recorder.Action) async throws -> Void)?
    let session = try Recorder.Machine.makeMachine().connect { send in
        callback = send
        return driver
    }
    let initial: Recorder.State = try checkTypes(Recorder.self, session.machine, action: .cancel, configuration: .init(), effects: (any DeviceEffects).self)
    guard initial.attempt == 7 else { throw ContractError.failed }
    guard try session.machine.isEnabled(.cancel), driver.received.isEmpty else { throw ContractError.failed }
    do {
        try session.send(.ambiguous)
        throw ContractError.failed
    } catch GeneratedMachineError.ambiguousAction {}
    guard driver.received.isEmpty else { throw ContractError.failed }
    try session.send(.cancel)
    let expected: [DeviceCommand] = [.stopWriter(attempt: 7), .stopWriter(attempt: 8),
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
@MainActor
func exerciseEnum() async throws {
    var received: [DeviceCommand] = []
    var callback: (@Sendable (CommandRecorder.Action) async throws -> Void)?
    let session = try CommandRecorder.Machine.makeMachine().connect { send in
        callback = send
        return { command in received.append(command) }
    }
    let initial: CommandRecorder.State = try checkTypes(CommandRecorder.self, session.machine, action: .cancel, configuration: .init(), effects: DeviceCommand.self)
    guard initial.attempt == 7 else { throw ContractError.failed }
    guard try session.machine.isEnabled(.cancel), received.isEmpty else { throw ContractError.failed }
    try session.send(.cancel)
    guard let callback else { throw ContractError.failed }
    try await callback(.finished)
    guard session.machine.state.attempt == 8,
          received == [.stopWriter(attempt: 7), .mark(name: "finished", enabled: true), .flush]
    else { throw ContractError.failed }
}
try await exercise()
try await exerciseEnum()
