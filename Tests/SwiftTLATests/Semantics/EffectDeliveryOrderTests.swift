import Foundation
import SwiftTLA
import Testing

@MainActor
struct EffectDeliveryOrderTests {
    private let begun: [EnumEffectDelivery.Output] = [.open(channel: 0), .label(name: "ready", urgent: true), .close]
    private let initial = DeliveryState(stage: 0)

    @Test("a rejected step leaves the machine unchanged and delivers no request")
    func rejectedStepCommitsNothing() throws {
        let session = try EffectDeliverySession.connect()

        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "stage == 1 does not hold")) { try session.send(.reply) }
        #expect(try session.state() == initial)
        #expect(session.log.records.isEmpty)

        try session.send(.begin)
        let committed = try session.state()
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "stage == 0 does not hold")) { try session.send(.begin) }
        #expect(try session.state() == committed)
        #expect(session.log.commands == begun)
    }

    @Test("Dispatch distinguishes snapshots whose only difference is the requested effect")
    func selectsHiddenEffectSnapshots() throws {
        let start = try EnumEffectDelivery(configuredWith: .init())
        var yields: [NativeBranchYield] = []
        try start.visitOutcomes(for: .split) { outcome in
            if case .step(let step) = outcome, let branch = step.branch { yields.append(branch) }
            return true
        }
        let alternatives = try start.successors(for: .split)
        // The machine runs the author's method, which records no branch number.
        #expect(yields.count == 2 && yields.allSatisfy { $0.arm == nil })
        try #require(alternatives.count == 2)
        #expect(alternatives.allSatisfy { $0.stage == start.stage })
        #expect(Set(alternatives.map(\.snapshot)).count == 2)
        let requests = try alternatives.map { try $0.describeEffects(arrivingAt: $0.snapshot) }
        #expect(requests.map(\.count) == [1, 1])
        #expect(Set(requests).count == 2)
        for alternative in alternatives {
            #expect(try start.successor(for: .split, matching: alternative.snapshot)?.snapshot == alternative.snapshot)
        }

        var commands: [EnumEffectDelivery.Output] = []
        let session = start.connect { command, _ in commands.append(command) }
        #expect(try start.successors(for: .reply).isEmpty)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "stage == 1 does not hold")) { try session.send(.reply) }
        #expect(session.machine.snapshot == start.snapshot)
        #expect(commands.isEmpty)

        // The two outcomes leave the same state and differ only in their output: a run takes one of them, never both.
        var picked: Set<EnumEffectDelivery.Output> = []
        for seed in UInt64(0)..<16 {
            var generator = SeededGenerator(state: seed)
            var machine = start
            let outputs = try machine.send(.split, using: &generator)
            #expect(outputs.count == 1)
            #expect(alternatives.contains { $0.snapshot == machine.snapshot })
            picked.formUnion(outputs)
        }
        #expect(picked == [.close, .open(channel: 0)])

        let startingSuccessors = try start.successors(for: .begin)
        try #require(startingSuccessors.count == 1)
        try session.send(.begin)
        let committed = session.machine.snapshot
        #expect(committed == startingSuccessors[0].snapshot)
        #expect(commands == begun)
    }

    @Test("equal yields commit one request")
    func equalYieldsCommitOneRequest() throws {
        typealias Model = AlternativeEffectCommit
        let start = try Model(configuredWith: .init())
        var yields: [NativeBranchYield] = []
        try start.visitOutcomes(for: .duplicate) { outcome in
            if case .step(let step) = outcome, let branch = step.branch { yields.append(branch) }
            return true
        }
        let duplicate = try start.successors(for: .duplicate)
        // The machine runs the author's method, which records no branch number.
        #expect(yields.count == 2 && yields.allSatisfy { $0.arm == nil })
        try #require(duplicate.count == 1)
        let destination = duplicate[0].snapshot
        #expect(duplicate[0].count == 7)

        var commands: [Model.Output] = []
        let session = start.connect { command, _ in commands.append(command) }
        try session.send(.duplicate)
        #expect(session.machine.snapshot == destination)
        #expect(commands == [.open(channel: 7)])
    }

    @Test("one step's requests arrive in issue order, after the commit and before send returns")
    func requestsArriveInIssueOrderAfterTheCommit() throws {
        let session = try EffectDeliverySession.connect()

        try session.send(.begin)

        // No suspension point separates `send` from this read. `open` carries the stage it was
        // issued with (0); every receiver call saw the committed stage (1).
        #expect(session.log.records.map(\.command) == begun)
        #expect(session.log.records.map(\.stage) == [1, 1, 1])
        #expect(try session.state() == DeliveryState(stage: 1))
    }

    @Test("a handler gets the state after the step that made its request")
    func handlerGetsTheStateOfTheStep() throws {
        var stages: [Int] = []
        let session = try EnumEffectDelivery(configuredWith: .init()).connect { _, state in stages.append(state.stage) }

        try session.send(.begin)

        // `open` was issued at stage 0; the step ended at stage 1, and every request arrives with that state.
        #expect(stages == [1, 1, 1])
    }

    @Test("a response a handler keeps for later is sent after send returns, and its requests follow")
    func handlerResponseIsSentAfterTheRun() throws {
        let session = try EffectDeliverySession.connect()
        var responses: [DeliveryStep] = []
        // A handler is synchronous and must not send. It keeps the response; the application sends it afterwards.
        session.log.onDelivery = { command in
            guard command == .open(channel: 0) else { return }
            responses.append(.reply)
        }

        try session.send(.begin)

        #expect(session.log.commands == begun)
        #expect(try session.state().stage == 1)
        #expect(responses == [.reply])

        for response in responses { try session.send(response) }

        #expect(session.log.commands == begun + [.close])
        #expect(session.log.records.map(\.stage) == [1, 1, 1, 2])
        #expect(try session.state().stage == 2)
    }

    @Test("requests are delivered on the main actor")
    func deliveryRunsOnTheMainActor() throws {
        let session = try EffectDeliverySession.connect()

        try session.send(.begin)
        try session.send(.reply)

        #expect(session.log.commands == begun + [.close])
        #expect(session.log.records.allSatisfy { $0.onMainThread })
    }

    @Test("a closed session throws a cancellation error and changes nothing")
    func closedSessionThrowsCancellation() throws {
        let session = try EffectDeliverySession.connect()

        session.close()

        #expect(throws: CancellationError.self) { try session.send(.begin) }
        #expect(try session.state().stage == 0)
        #expect(session.log.records.isEmpty)
    }
}
