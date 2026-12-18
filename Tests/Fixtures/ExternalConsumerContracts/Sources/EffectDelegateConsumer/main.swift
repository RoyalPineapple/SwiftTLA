import Foundation
import SwiftTLA
import SwiftTLAMacros

@TLAModel(effects: DeviceCommand.self)
public struct Recorder {
    private(set) public var attempt: Int = 7

    @Action public mutating func cancel() throws {
        try require(attempt == 7)
        effects.stopWriter(attempt: attempt)
        attempt = 8
        effects.stopWriter(attempt: attempt)
        effects.mark(name: "finished", enabled: true)
    }

    @Action public mutating func finished() throws {
        try require(attempt == 8)
        effects.flush()
    }

    @Action public mutating func ambiguous() throws {
        let flush = try oneOf(Set<Bool>([false, true]))
        if flush {
            effects.flush()
        } else {
            effects.stopWriter(attempt: attempt)
        }
    }
}

/// Keeps the requests a session hands to its handler.
@MainActor
final class Driver {
    var received: [DeviceCommand] = []
    var onCommand: ((DeviceCommand) -> Void)?

    func record(_ command: DeviceCommand) {
        received.append(command)
        onCommand?(command)
    }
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
        return { command in driver.record(command) }
    }
    let initial: Recorder.State = try checkTypes(Recorder.self, session.machine, action: .cancel, configuration: .init(), effects: DeviceCommand.self)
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
guard CommandLine.arguments.count == 1 else { throw ContractError.failed }
try await exercise()
try await exercisePaired()
try await RecorderWorker().exerciseActorNeutral()
