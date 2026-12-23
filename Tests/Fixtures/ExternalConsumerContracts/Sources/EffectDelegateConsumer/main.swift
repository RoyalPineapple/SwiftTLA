import Foundation
import SwiftTLA

/// Keeps the requests a session hands to its handler.
@MainActor
final class Driver {
    var received: [Recorder.Output] = []
    var onCommand: ((Recorder.Output) -> Void)?

    func record(_ command: Recorder.Output) {
        received.append(command)
        onCommand?(command)
    }
}

enum ContractError: Error { case failed }

// Type-check the public contract from a client that knows only the model.
enum CheckTypes<M: ModelDefinition> {
    static func state(of machine: M.Machine, action: M.Action, configuration: M.Configuration,
                      effects: M.Effects.Type) throws -> M.State {
        _ = try machine.formalCall(for: action)
        return machine.state
    }
}

@MainActor
func exercise() async throws {
    let driver = Driver()
    let session = try Recorder.Machine.makeMachine().connect { command, _ in driver.record(command) }
    let initial: Recorder.State = try CheckTypes<Recorder>.state(of: session.machine, action: .cancel,
        configuration: .init(), effects: Recorder.Output.self)
    guard initial.attempt == 7 else { throw ContractError.failed }
    guard try session.machine.isEnabled(.cancel), driver.received.isEmpty else { throw ContractError.failed }
    do {
        try session.send(.ambiguous)
        throw ContractError.failed
    } catch GeneratedMachineError.ambiguousAction {}
    guard driver.received.isEmpty else { throw ContractError.failed }
    var expectedMachine = session.machine
    try expectedMachine.step(.cancel)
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
    try session.send(.finished)
    guard driver.received == expectedRecorderRequests + [.flush] else { throw ContractError.failed }
}
guard CommandLine.arguments.count == 1 else { throw ContractError.failed }
try await exercise()
try await exerciseWired()
try await RecorderWorker().exerciseActorNeutral()
