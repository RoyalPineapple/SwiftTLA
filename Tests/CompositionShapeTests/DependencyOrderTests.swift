@_spi(Checking) @testable import SwiftTLA
import Testing

struct DependencyOrderTests {
    private func raw<M: StateMachine>(_ source: M, for action: M.Action? = nil,
                                      limit: Int = .max) throws -> [MachineStep<M>] {
        var row: [MachineStep<M>] = []
        try source.visitOutcomes(for: action) { event in
            if case .step(let step) = event { row.append(step) }
            return row.count < limit
        }
        return row
    }

    @Test("An outside action needs no probe when the only enabled site belongs to the holder")
    func inputFirst() throws {
        let start = try _CheckedSubject<OwnTick>(configuredWith: .init())
        let row = try raw(start)
        #expect(row.map(\.inside) == [nil, 1])
        #expect(row.map(\.action) == [.press, ._inside_self(.tick)])
        #expect(try raw(start, limit: 1).map(\.action) == [.press])
        #expect(try start.successors().map(\.action) == [.press, ._inside_self(.tick)])
    }

    @Test("Each choice keeps its physical slot after the inputs, whether silent or moving")
    func retainsBothBindings() throws {
        typealias Machine = _CheckedSubject<MixedHolder>
        var root = MixedHolder()
        root.start(moving: false)
        let quiet = try Machine(configuredWith: .init())._systemStored(root)
        let row = try raw(quiet)
        let inputs = try quiet.inputCandidates()
        let offset = inputs.count
        try #require(!inputs.isEmpty && row.count == offset + 2)
        #expect(row.suffix(2).map(\.inside) == [1, 1])
        #expect(row.suffix(2).allSatisfy { $0.successor.snapshot == quiet.snapshot })
        #expect(row.prefix(offset).allSatisfy { $0.inside == nil })
        #expect(row.prefix(offset).map(\.action) == inputs)
        #expect(inputs.contains(.cancel))
        #expect(try quiet.successors().map(\.action) == inputs)
        #expect(try raw(quiet, for: .cancel).map(\.action) == [.cancel])

        let run = try CheckerRun.validate(initialMachines: [quiet], maximumStates: 16,
            checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false,
            stopOnReachability: false, fairness: [], retaining: true, observe: { _ in })
        let graph = try #require(run.graph)
        #expect(graph.topology.offsets[1] == row.count)
        #expect(Array(graph.topology.targets.dropFirst(offset).prefix(2)) == [1, 1])
        var receipts: [ChoiceReceipt] = []
        try quiet.visitOutcomes(for: nil, resuming: nil) { event in
            guard case .step(let move) = event else { return true }
            guard move.inside != nil else { return true }
            let n = offset + receipts.count + 1
            let script = try #require(move.recordedBinding().choice)
            receipts.append(.init(slot: n, visit: n, ordinal: n, script: script))
            return receipts.count < 2
        }
        #expect(receipts.map(\.script.taken) == [[0], [1]])
        for i in [0, 1] {
            func matches(_ receipt: ChoiceReceipt) throws -> Bool {
                var cursor = try ConcreteReplay(quiet)
                let slot = offset + i + 1
                return try cursor.confirm(from: quiet.snapshot, action: row[slot - 1].action, target: quiet.snapshot,
                                          ordinal: slot, choice: receipt, at: (slot, slot))
            }
            #expect(try matches(receipts[i]))
            #expect(try !matches(receipts[1 - i]))
        }

        root.start(moving: true)
        let busy = try Machine(configuredWith: .init())._systemStored(root)
        let alternatives = try raw(busy)
        #expect(alternatives.prefix(offset).map(\.action) == inputs)
        #expect(alternatives.dropFirst(offset).map(\.inside) == [1, 1])
        #expect(alternatives.dropFirst(offset).map { $0.successor.snapshot == busy.snapshot } == [true, false])
        #expect(try raw(busy, for: .cancel).map(\.action) == [.cancel])
        #expect(try busy.isEnabled(.cancel))
        var offered = 0
        try busy.visitLive(.cancel, inputOnly: true) { _ in offered += 1; return true }
        #expect(offered == 1)
    }

    @Test("The input precedes the local and held turns in both projections")
    func localTurnDoesNotDecideReadiness() throws {
        let root = try _CheckedSubject<OwnTickW>(configuredWith: .init())
        let busy = try raw(root)
        #expect(busy.map(\.inside) == [nil, 1, 2])
        #expect(try raw(root, for: .press).map(\.action) == [.press])
        var settled = root
        try settled.step(._inside_w(.a))
        try settled.step(._inside_w(.b))
        let cleared = try raw(settled)
        #expect(cleared.map(\.inside) == [nil, 1])
        #expect(cleared.map(\.action) == [.press, ._inside_self(.tick)])
        var streaming: [_CheckedSubject<OwnTickW>.Action] = []
        _ = try settled.visitSuccessors { action, _ in streaming.append(action); return true }
        #expect(streaming == cleared.map(\.action))
        #expect(try settled.successors().map(\.action) == [.press, ._inside_self(.tick)])
        var offered = 0
        try settled.visitLive(.press, inputOnly: true) { _ in offered += 1; return true }
        #expect(offered == 1)
    }

    @Test("A failing second binding preserves the offered inputs and names the actual process turn")
    func earlierFault() throws {
        var tree = ReadinessTree()
        tree.arm(failAt: 1)
        let start = try _CheckedSubject<ReadinessTree>(configuredWith: .init())._systemStored(tree)
        var sites: [Int?] = []
        do {
            try start.visitOutcomes(for: nil) { event in
                if case .step(let move) = event { sites.append(move.inside) }
                return true
            }
            Issue.record("Expected the second binding to fail")
        } catch let failure as MachineActionEvaluationFailure<_CheckedSubject<ReadinessTree>.Action> {
            #expect(failure.action == ._inside_left(._inside_witness(.poll)))
            guard case .assertionFailed = failure.reason else { Issue.record("Wrong evaluation fault"); return }
        }
        let prefix: [Int?] = [nil, nil, nil, nil, nil, 1]
        #expect(sites == prefix)
        #expect(try raw(start, limit: prefix.count).map(\.inside) == prefix)
        let summary = try CheckerRun.run(initialMachines: [start], maximumStates: 6,
            checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { _ in }
        #expect(summary.states == 5 && summary.edges == 6)
        #expect(summary.firstEvaluationFailure != nil)
    }

    @Test("A dynamic roster without holding turns still offers the decisive input first")
    func dynamicInputFirst() throws {
        func verify<M: StateMachine>(_ start: M, _ action: M.Action, _ claim: M.Property) throws {
            #expect(try raw(start, limit: 1).map(\.action) == [action])
            let run = try CheckerRun.run(initialMachines: [start], maximumStates: 2,
                checking: .init(properties: [claim], checkDeadlock: false), stopOnViolation: true) { _ in }
            #expect(run.completion == .decisiveViolation)
            #expect(run.violatedInvariants == [claim])
            #expect(run.firstEvaluationFailure == nil)
        }
        try verify(_CheckedSubject<EmptyDecision>(configuredWith: .init()), .enter, .closed)
        try verify(_CheckedSubject<FamilyDecision>(configuredWith: .init()), .enter, .closed)
    }

    @Test("A pending-delivery predicate needs no idle probe, even through a helper")
    func pendingBeforeFault() throws {
        typealias Machine = _CheckedSubject<PendingBeforeFault>
        var start = try Machine(configuredWith: .init())
        #expect(try start.violatedInvariants(checking: [.empty], atLevel: 0).isEmpty)
        do {
            _ = try start.isIdle
            Issue.record("An idle observation should reach the failing poll")
        } catch let failure as MachineActionEvaluationFailure<Machine.Action> {
            #expect(failure.action == ._inside_self(.poll))
            guard case .assertionFailed = failure.reason else { Issue.record("Wrong evaluation fault"); return }
        }
        try start.step(.submit)
        #expect(try start.violatedInvariants(checking: [.empty], atLevel: 1) == [.empty])
    }

    @Test("The first input can settle the check before an independent process assertion")
    func decisiveInput() throws {
        typealias Machine = _CheckedSubject<DecisionBeforeFault>
        let start = try Machine(configuredWith: .init())
        let checks = ModelChecks<Machine.Property>(properties: [.closed], checkDeadlock: false)
        let decisive = try CheckerRun.run(initialMachines: [start], maximumStates: 2, checking: checks,
                                          stopOnViolation: true) { _ in }
        #expect(decisive.completion == .decisiveViolation)
        // The rejected arrival is a finding, before new-state admission.
        #expect(decisive.states == 1 && decisive.edges == 0)
        #expect(decisive.violatedInvariants == [.closed])
        #expect(decisive.firstEvaluationFailure == nil)
        #expect(throws: ExplorationError.stateLimitExceeded(1)) {
            _ = try CheckerRun.run(initialMachines: [start], maximumStates: 1,
                checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { _ in }
        }
        var issued: [Machine.Action] = []
        let complete = try CheckerRun.run(initialMachines: [start], maximumStates: 2,
            checking: checks, stopOnViolation: false) { event in
            switch event {
            case .edge(_, let action, _), .evaluationFailure(_, let action, _): issued.append(action)
            default: break
            }
        }
        #expect(issued == [.enter, ._inside_self(.poll)])
        #expect(complete.firstEvaluationFailure != nil)
        #expect(complete.violatedInvariants == decisive.violatedInvariants)
    }
}

// Only the first member receives the holder's single external binding.
private protocol ArmingSites: AliasedSites where OwnAction == ReadinessWitness.Action {}

extension ArmingSites {
    static func _isInput(_ action: Action) -> Bool { _ownAction(action) != nil }
    static func _acceptsArguments(_ action: Action, on _: Model, refusals: RefusalReasons?) throws -> Bool { _isInput(action) }
    static var _ownerInputs: [String: String] { ["arm": "arm"] }
    static func _visitOwnerInputs(_: Model, pools _: MemberIDPools, _ visit: (Action) throws -> Void) throws {
        try visit(.arm(failAt: 2))
    }
    static func _ownAction(_ action: Action) -> OwnAction? {
        action == .arm(failAt: 2) ? action : nil
    }
    static func _ownerCall(_ action: OwnAction) throws -> FormalActionCall {
        try ReadinessWitness._systemFormalCall(for: action)
    }
    static func perform(_ action: OwnAction, on model: inout Model, choices _: ChoiceScript?,
                        assertions _: _AuthoredAssertions?) throws -> TransitionEffectObservation? {
        guard case .arm(let failAt) = action else { throw ModelCompositionError.unsupportedInput(Model.self, action) }
        var members = model.members
        var first = try members[0].machine(as: ReadinessWitness.self)
        first.arm(failAt: failAt)
        members[0] = SystemMemberState(first)
        model = SerialSites(members)
        return nil
    }
}

// Four equal labels alternate between owned and linked members in declaration order.
private enum AlternatingNetwork: ArmingSites {
    typealias Model = SerialSites
    @TaskLocal static var projections: Locked<Int>?

    static func store(_ model: Model, into storage: SystemModels) throws -> [SystemMemberState] {
        // Count source projections separately from installing the input result.
        if storage.members.isEmpty { projections?.withLock { $0 += 1 } }
        return model.members
    }

    static var _hasLinkedMembers: Bool { true }
    static var members: [SystemMember<Self>] {
        (1...4).map { number in
            SystemMember(ReadinessWitness.self, role: "site\(number)", linked: number.isMultiple(of: 2),
                         action: { $0 }, memberAction: { $0 }, property: { $0 })
        }
    }
}

// A leaf machine owns the claim for its own poll assertion. The held call
// through the generated branch instead raises the real evaluation error
// already exercised by earlierFault. Only site 1 receives the input.
private enum FailingNetwork: ArmingSites {
    typealias Model = SerialSites
    static var _hasLinkedMembers: Bool { true }
    static var members: [SystemMember<Self>] {
        let source = SystemMember<Self>(ReadinessWitness.self, role: "site1",
                                       action: { $0 }, memberAction: { $0 }, property: { $0 })
        return [source] + (2...4).map { number in
            SystemMember(_CheckedSubject<ReadinessBranch>.self, role: "site\(number)", linked: number.isMultiple(of: 2),
                action: { _ in .poll },
                memberAction: { $0 == .poll ? ._inside_witness(.poll) : nil },
                property: { switch $0 { case .witness(let property): return property } })
        }
    }
}

extension DependencyOrderTests {
    private func network(armed: Bool = true) throws -> SystemSnapshot<AlternatingNetwork> {
        let members = try (1...4).map { _ in
            var member = try ReadinessWitness(configuredWith: .init())
            if armed { try member.step(.arm(failAt: 2)) }
            return SystemMemberState(member)
        }
        return .init(members: members,
                     configuration: .init(value: EmptyModelConfiguration()), owner: NetworkOwner(SerialSites(members)))
    }

    @Test("The same live roster supplies every input and turn in one visit")
    func bindsTheSourceOnce() throws {
        let source = try network()
        let count = Locked(0)
        var row: [Int?] = []
        try AlternatingNetwork.$projections.withValue(count) {
            try source.visitOutcomes(for: nil) { event in
                if case .step(let step) = event { row.append(step.inside) }
                return true
            }
        }
        #expect(row == [nil, 1, 1, 2, 2, 3, 3, 4, 4])
        #expect(count.withLock { $0 } == 1)
    }

    @Test("A quiet live sweep binds the source once for all four refused sites")
    func bindsTheScheduleOnce() throws {
        let source = try network(armed: false)
        let count = Locked(0)
        var order = _TurnOrder()
        try order.execution.begin(inDomain: true)
        let run = MachineRun<SystemSnapshot<AlternatingNetwork>>()
        let taken = try AlternatingNetwork.$projections.withValue(count) {
            try run.take(source, schedule: &order)
        }
        #expect(taken == nil)
        #expect(order.execution.scheduler.order == [1, 2, 3, 4])
        #expect(order.execution.committed == 0)
        #expect(count.withLock { $0 } == 1)
    }

    @Test("The outside offer precedes all four sites, including when idle was already observed")
    func beforeSites() throws {
        let source = try network()
        let row = try raw(source)
        let order: [Int?] = [nil, 1, 1, 2, 2, 3, 3, 4, 4]
        #expect(row.map(\.inside) == order)
        #expect(row.allSatisfy { $0.successor.snapshot == source.snapshot })
        #expect(try raw(source, for: .arm(failAt: 2)).map(\.inside) == [nil])
        for length in 1...order.count {
            let prefix = Array(order.prefix(length))
            #expect(try raw(source, limit: length).map(\.inside) == prefix)
            let pending = PendingSource(source)
            let idle = try source.isIdle(reading: pending.query)
            #expect(!idle)
            var seen: [Int?] = []
            try pending.visit { event in
                if case .step(let step) = event { seen.append(step.inside) }
                return seen.count < length
            }
            #expect(seen == prefix)
        }
        let visible = try source.successors()
        #expect(visible.first?.action == .arm(failAt: 2))
        #expect(visible.count == 5)
        let run = try CheckerRun.validate(initialMachines: [source], maximumStates: 1,
            checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false,
            stopOnReachability: false, fairness: [], retaining: true, observe: { _ in })
        let graph = try #require(run.graph)
        #expect(run.summary.states == 1 && run.summary.edges == 9)
        #expect(graph.topology.offsets == [0, 9])
        #expect(graph.topology.targets == Array(repeating: 1, count: 9))
    }

    @Test("A fault at any later site preserves the input and each preceding physical slot")
    func networkFaultBoundaries() throws {
        typealias Network = SystemSnapshot<FailingNetwork>
        for site in [2, 3, 4] {
            var witness = try ReadinessWitness(configuredWith: .init())
            try witness.step(.arm(failAt: 2))
            let others = try (2...4).map { number in
                var branch = ReadinessBranch()
                branch.arm(failAt: site == number ? 0 : 2)
                let stored = try _CheckedSubject<ReadinessBranch>(configuredWith: .init())._systemStored(branch)
                return SystemMemberState(stored)
            }
            let members = [SystemMemberState(witness)] + others
            let source = Network(members: members,
                                 configuration: .init(value: EmptyModelConfiguration()), owner: NetworkOwner(SerialSites(members)))
            var seen: [Int?] = []
            do {
                try source.visitOutcomes(for: nil) { event in
                    if case .step(let step) = event { seen.append(step.inside) }
                    return true
                }
                Issue.record("Expected an assertion at site \(site)")
            } catch let failure as MachineActionEvaluationFailure<Network.Action> {
                #expect(failure.action == .poll)
                guard case .assertionFailed = failure.reason else { Issue.record("Wrong evaluation fault"); return }
            }
            let prefix: [Int?] = [nil, 1, 1, 2, 2, 3, 3]
            #expect(seen == Array(prefix.prefix(1 + (site - 1) * 2)))
            #expect(try raw(source, limit: seen.count).map(\.inside) == seen)
            let summary = try CheckerRun.run(initialMachines: [source], maximumStates: 1,
                checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { _ in }
            #expect(summary.firstEvaluationFailure != nil)
            #expect(summary.states == 1 && summary.edges == seen.count)
        }
    }
}
