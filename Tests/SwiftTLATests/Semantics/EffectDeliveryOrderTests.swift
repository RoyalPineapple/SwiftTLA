import Foundation
import SwiftTLA
import Testing

@MainActor
struct EffectDeliveryOrderTests {
    private let begun: [DeliveryCommand] = [.open(channel: 0), .label(name: "ready", urgent: true), .close]
    private let initial = DeliveryState(stage: 0, load: .max)

    @Test("a rejected step leaves the machine unchanged and delivers no request",
          arguments: EffectReceiverForm.allCases)
    func rejectedStepCommitsNothing(form: EffectReceiverForm) throws {
        let session = try form.connect()

        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try session.send(.reply) }
        #expect(throws: GeneratedMachineError.ambiguousAction) { try session.send(.split) }
        // The overflowing step wrote the stage and requested close before its second write failed.
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])) {
            try session.send(.overflow)
        }
        #expect(try session.state() == initial)
        #expect(session.log.records.isEmpty)

        try session.send(.begin)
        let committed = try session.state()
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try session.send(.begin) }
        #expect(throws: GeneratedMachineError.ambiguousAction) { try session.send(.split) }
        #expect(try session.state() == committed)
        #expect(session.log.commands == begun)
    }

    @Test("Dispatch distinguishes snapshots whose only difference is the requested effect")
    func selectsHiddenEffectSnapshots() throws {
        let start = try EnumEffectDelivery.Machine.makeMachine()
        var context = CheckingContext(registers: try start.initialCheckingRegisters())
        context.startRecordingBranchYields()
        let alternatives = try start.successors(for: .split, checking: &context)
        let yields = context.finishRecordingBranchYields()
        #expect(yields.map(\.retained) == [true, true])
        #expect(Set(yields.compactMap(\.arm)).count == 2)
        try #require(alternatives.count == 2)
        #expect(alternatives.allSatisfy { $0.state == start.state })
        #expect(Set(alternatives.map(\.snapshot)).count == 2)
        let requests = try alternatives.map { try $0.describeEffects(arrivingAt: $0.snapshot) }
        #expect(requests.map(\.count) == [1, 1])
        #expect(Set(requests).count == 2)
        for alternative in alternatives {
            #expect(try start.successor(for: .split, matching: alternative.snapshot)?.snapshot == alternative.snapshot)
        }

        var commands: [DeliveryCommand] = []
        let session = start.connect { _ in { commands.append($0) } }
        #expect(try start.successors(for: .reply).isEmpty)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try session.send(.reply) }
        #expect(throws: GeneratedMachineError.ambiguousAction) { try session.send(.split) }
        #expect(session.machine.snapshot == start.snapshot)
        #expect(commands.isEmpty)

        let startingSuccessors = try start.successors(for: .begin)
        try #require(startingSuccessors.count == 1)
        try session.send(.begin)
        let committed = session.machine.snapshot
        #expect(committed == startingSuccessors[0].snapshot)
        #expect(commands == begun)

        let overflow = NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])
        var visited = 0
        #expect(throws: overflow) {
            try session.machine.visitSuccessors(for: .overflow, checking: &context) { _ in
                visited += 1
                return true
            }
        }
        #expect(visited == 0)
        #expect(throws: overflow) { try session.send(.overflow) }
        #expect(session.machine.snapshot == committed)
        #expect(commands == begun)
    }

    @Test("equal yields commit one request, while overflow on either side of a yield prevents delivery")
    func alternativesDeliverOnlyAfterAUniqueSuccessfulCommit() throws {
        typealias Model = AlternativeEffectCommit
        let start = try Model.Machine.makeMachine()
        var context = CheckingContext(registers: try start.initialCheckingRegisters())
        context.startRecordingBranchYields()
        let duplicate = try start.successors(for: .duplicate, checking: &context)
        let yields = context.finishRecordingBranchYields()
        #expect(yields.map(\.retained) == [true, false])
        #expect(Set(yields.compactMap(\.arm)).count == 2)
        let locations = try yields.map { yield in
            let arm = try #require(yield.arm)
            return try #require(Model.Machine.authoredBranchLocations[arm])
        }
        #expect(Set(locations.map(\.line)).count == 2)
        #expect(locations.allSatisfy { $0.fileID.hasSuffix("EffectDeliveryOrderFixtures.swift") })
        try #require(duplicate.count == 1)
        let destination = duplicate[0].snapshot
        #expect(duplicate[0].state.count == 7)

        var arrivals: [Model.Action: [Model.Machine.Snapshot]] = [:]
        var failures: [Model.Action: [NativeMachineEvaluationError]] = [:]
        _ = try start.visitValidationOutcomes(checking: &context) { action, machine in
            arrivals[action, default: []].append(machine.snapshot)
            return true
        } onEvaluationFailure: { action, failure in
            failures[action, default: []].append(failure)
            return true
        }
        let reason = NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])
        #expect(arrivals == [.duplicate: [destination], .overflowFirst: [destination], .overflowLast: [destination]])
        #expect(failures == [.overflowFirst: [reason], .overflowLast: [reason]])

        var commands: [DeliveryCommand] = []
        let session = start.connect { _ in { command in commands.append(command) } }
        for action in [Model.Action.overflowFirst, .overflowLast] {
            let found = try start.successor(for: action, matching: destination)
            #expect(found?.snapshot == destination)
            #expect(commands.isEmpty && session.machine.snapshot == start.snapshot)
            #expect(throws: reason) { try session.send(action) }
            #expect(session.machine.snapshot == start.snapshot)
            #expect(commands.isEmpty)
        }
        try session.send(.duplicate)
        #expect(session.machine.snapshot == destination)
        #expect(commands == [.open(channel: 7)])
    }

    @Test("one step's requests arrive in issue order, after the commit and before send returns",
          arguments: EffectReceiverForm.allCases)
    func requestsArriveInIssueOrderAfterTheCommit(form: EffectReceiverForm) throws {
        let session = try form.connect()

        try session.send(.begin)

        // No suspension point separates `send` from this read. `open` carries the stage it was
        // issued with (0); every receiver call saw the committed stage (1).
        #expect(session.log.records.map(\.command) == begun)
        #expect(session.log.records.map(\.stage) == [1, 1, 1])
        #expect(try session.state() == DeliveryState(stage: 1, load: .max))
    }

    @Test("an action a handler sends back runs after all of the step's requests were delivered",
          arguments: EffectReceiverForm.allCases)
    func handlerResponseRunsAfterTheDeliveryLoop(form: EffectReceiverForm) async throws {
        let session = try form.connect()
        let respond = session.respond
        var responses: [Task<Void, any Error>] = []
        // A handler is synchronous and the closure is async, so a handler cannot await it.
        // It can only start a task. This handler does so on the first of three requests.
        session.log.onDelivery = { command in
            guard command == .open(channel: 0) else { return }
            responses.append(Task { try await respond(.reply) })
        }

        try session.send(.begin)

        #expect(session.log.commands == begun)
        #expect(try session.state().stage == 1)
        #expect(responses.count == 1)

        for response in responses { try await response.value }

        #expect(session.log.commands == begun + [.close])
        #expect(session.log.records.map(\.stage) == [1, 1, 1, 2])
        #expect(try session.state().stage == 2)
    }

    @Test("requests are delivered on the main actor, also for an action sent from another executor",
          arguments: EffectReceiverForm.allCases)
    func deliveryRunsOnTheMainActor(form: EffectReceiverForm) async throws {
        let session = try form.connect()
        let respond = session.respond

        try session.send(.begin)
        try await Task.detached { try await respond(.reply) }.value

        #expect(session.log.commands == begun + [.close])
        #expect(session.log.records.allSatisfy { $0.onMainThread })
    }

    @Test("a step sent from another executor runs on the main actor")
    func stepRunsOnTheMainActor() async throws {
        let log = DeliveryLog()
        var respond: (@Sendable (DeliveryStep) async throws -> Void)?
        // The session is wired by hand so that the step itself can record where it runs.
        let session = TransitionEffectSession<Int, DeliveryStep, DeliveryCommandRequests>.connect(
            machine: 0,
            performing: { count, _ in
                log.stepsOnMainThread.append(runsOnMainActor())
                count += 1
                return []
            },
            receiving: { send in
                respond = send
                return { command in log.record(command) }
            })
        let send = try #require(respond)

        try session.send(.begin)
        try await Task.detached { try await send(.reply) }.value

        #expect(session.machine == 2)
        #expect(log.stepsOnMainThread == [true, true])
    }

    // Documents a limit: a response the machine cannot accept is dropped unless the caller handles the error.
    @Test("a response the machine cannot accept throws to its sender and changes nothing",
          arguments: EffectReceiverForm.allCases)
    func unacceptedResponseThrowsAndChangesNothing(form: EffectReceiverForm) async throws {
        let session = try form.connect()
        let respond = session.respond
        try session.send(.begin)
        try await respond(.reply)
        let committed = try session.state()

        await #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try await respond(.reply) }

        #expect(try session.state() == committed)
        #expect(session.log.commands == begun + [.close])
    }

    // Documents a limit: a receiver that outlives its session cannot send; its closure throws CancellationError.
    @Test("the receiver's send closure throws a cancellation error after the session is released",
          arguments: EffectReceiverForm.allCases)
    func sendClosureThrowsCancellationAfterRelease(form: EffectReceiverForm) async throws {
        let session = try form.connect()
        let respond = session.respond

        session.release()

        await #expect(throws: CancellationError.self) { try await respond(.begin) }
        #expect(session.log.records.isEmpty)
    }
}
