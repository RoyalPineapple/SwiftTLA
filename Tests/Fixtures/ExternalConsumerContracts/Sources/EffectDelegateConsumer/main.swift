import Foundation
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
    var onCommand: ((DeviceCommand) -> Void)?

    private func record(_ command: DeviceCommand) {
        received.append(command)
        onCommand?(command)
    }

    func stopWriter(attempt: Int) { record(.stopWriter(attempt: attempt)) }
    func mark(name: String, enabled: Bool) { record(.mark(name: name, enabled: enabled)) }
    func flush() { record(.flush) }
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
    var expectedMachine = session.machine
    try expectedMachine.send(.cancel)
    var callbackSnapshots: [Recorder.Machine.Snapshot] = []
    driver.onCommand = { _ in callbackSnapshots.append(session.machine.snapshot) }
    defer { driver.onCommand = nil }
    try session.send(.cancel)
    guard session.machine.state.attempt == 8, driver.received == expectedRecorderRequests,
          callbackSnapshots == Array(repeating: expectedMachine.snapshot, count: 3)
    else { throw ContractError.failed }
    recordBoundary("single-main delivered in order after commit")
    do {
        try session.send(.cancel)
        throw ContractError.failed
    } catch GeneratedMachineError.noMatchingSuccessor {}
    guard let callback else { throw ContractError.failed }
    try await callback(.finished)
    guard driver.received == expectedRecorderRequests + [.flush] else { throw ContractError.failed }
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
switch CommandLine.arguments.dropFirst().first {
case nil:
    try await exercise()
    try await exerciseEnum()
    try await exercisePaired()
    try await RecorderWorker().exerciseActorNeutral()
case "single-worker":
    let driver = await makeTracingDriver()
    try await RecorderWorker().exerciseSingle(driver: driver)
case "paired-worker":
    let driver = await makeTracingDriver()
    try await RecorderWorker().exercisePair(driver: driver)
default:
    throw ContractError.failed
}
