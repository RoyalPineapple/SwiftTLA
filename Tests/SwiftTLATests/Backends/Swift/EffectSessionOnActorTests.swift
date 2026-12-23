import SwiftTLA
import Testing

/// A session connected inside an actor steps and delivers on that actor.
struct EffectSessionOnActorTests {
    private let begun: [EnumEffectDelivery.Output] = [.open(channel: 0), .label(name: "ready", urgent: true), .close]

    @Test("one step's requests arrive on the session's actor in issue order, after the commit")
    func requestsArriveOnTheActorInIssueOrder() async throws {
        let worker = DeliveryWorker()
        try await worker.connectGeneratedMachine()

        try await worker.send(.begin)

        // Every receiver call checked that it ran on the worker, and saw the committed stage (1).
        #expect(await worker.records.map(\.command) == begun)
        #expect(await worker.records.map(\.stage) == [1, 1, 1])
        #expect(await worker.stage == 1)
    }

    @Test("an action sent from another task through the actor steps and delivers on the session's actor")
    func responseFromAnotherTaskArrivesOnTheActor() async throws {
        let worker = DeliveryWorker()
        try await worker.connectGeneratedMachine()
        try await worker.send(.begin)

        try await Task.detached { try await worker.send(.reply) }.value

        #expect(await worker.records.map(\.command) == begun + [.close])
        #expect(await worker.records.map(\.stage) == [1, 1, 1, 2])
        #expect(await worker.stage == 2)
    }

    @Test("actions sent in order from one task are taken in that order")
    func responsesKeepTheirOrder() async throws {
        let worker = DeliveryWorker()
        try await worker.connectGeneratedMachine()

        // `reply` is enabled only after `begin`: the other order would throw.
        try await Task.detached {
            try await worker.send(.begin)
            try await worker.send(.reply)
        }.value

        #expect(await worker.records.map(\.command) == begun + [.close])
    }

    @Test("an action the machine cannot accept throws to its sender and changes nothing")
    func unacceptedResponseThrowsAndChangesNothing() async throws {
        let worker = DeliveryWorker()
        try await worker.connectGeneratedMachine()

        await #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "stage == 1 does not hold")) { try await worker.send(.reply) }

        #expect(await worker.stage == 0)
        #expect(await worker.records.isEmpty)
    }

    @Test("a closed session refuses a send, and its machine stays readable")
    func closedSessionRefusesEverySend() async throws {
        let worker = DeliveryWorker()
        try await worker.connectGeneratedMachine()
        try await worker.send(.begin)

        await worker.close()

        // `reply` is enabled in this state: only the close refuses it.
        await #expect(throws: CancellationError.self) { try await worker.send(.reply) }
        #expect(await worker.stage == 1)
        #expect(await worker.records.map(\.command) == begun)

        // The machine of the closed session continues in a new one.
        let machine = try #require(await worker.machine)
        let next = DeliveryWorker()
        try await next.connectGeneratedMachine(continuing: machine)
        try await next.send(.reply)
        #expect(await next.stage == 2)
    }

    @Test("a new session on another actor continues from a copied machine, and the old session keeps its own")
    func copiedMachineContinuesOnAnotherActor() async throws {
        let first = DeliveryWorker()
        try await first.connectGeneratedMachine()
        try await first.send(.begin)
        let machine = try #require(await first.machine)

        let second = DeliveryWorker()
        try await second.connectGeneratedMachine(continuing: machine)
        // `reply` is enabled only after `begin`: the new session starts from the copied state.
        try await second.send(.reply)

        // The receiver of the new session checked that it ran on the second worker.
        #expect(await second.records == [DeliveryRecord(command: .close, stage: 2, onMainThread: false)])
        #expect(await second.stage == 2)
        // The old session saw none of it, and still takes its own `reply`.
        #expect(await first.records.map(\.command) == begun)
        #expect(await first.stage == 1)
        try await first.send(.reply)
        #expect(await first.records.map(\.command) == begun + [.close])
        #expect(await second.records.count == 1)
    }

    @MainActor
    @Test("a new session on the main actor continues from a machine copied out of another actor")
    func copiedMachineContinuesOnTheMainActor() async throws {
        let worker = DeliveryWorker()
        try await worker.connectGeneratedMachine()
        try await worker.send(.begin)
        let machine = try #require(await worker.machine)

        let log = DeliveryLog()
        let session = machine.connect { command, _ in log.record(command) }
        log.readStage = { session.machine.state.stage }
        try session.send(.reply)

        // `record` traps when it does not run on the main actor.
        #expect(log.records == [DeliveryRecord(command: .close, stage: 2, onMainThread: true)])
        #expect(await worker.records.map(\.command) == begun)
        #expect(await worker.stage == 1)
    }

    @Test("a session cannot leave its actor, be made without an actor, or be used as a Sendable value")
    func sessionCannotLeaveItsActor() throws {
        let build = try buildExternalConsumer("InvalidEffectSessionTransfer")
        #expect(build.status != 0)
        #expect(build.output.contains("'session' cannot exit actor-isolated context"), "\(build.output)")
        #expect(build.output.contains("call to actor-isolated instance method 'connect(_:isolation:)' in a synchronous nonisolated context"),
                "\(build.output)")
        #expect(build.output.contains("to 'Sendable' is unavailable"), "\(build.output)")
        // Nothing else is wrong: the connect inside the actor compiles. Only the three invalid lines have errors.
        let lines = Set(build.output.split(separator: "\n")
            .filter { $0.contains("InvalidEffectSessionTransfer/main.swift:") && $0.contains(": error: ") }
            .map { $0.split(separator: ":")[1] })
        #expect(lines.count == 3, "\(build.output)")
    }
}
