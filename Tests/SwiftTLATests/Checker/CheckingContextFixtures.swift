import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// Handwritten checking visitor on a publicly conforming machine, with transitions delegated to generated code.
struct CheckingContextProbe: GeneratedModelMachine {
    typealias Machine = ConvergingFrontiers.Machine
    typealias Snapshot = Machine.Snapshot
    typealias Action = ConvergingFrontiers.Action
    typealias Property = Machine.Property

    struct CheckingRegisters: Sendable {
        var visited: Set<Int> = []
    }
    enum Failure: Error {
        case lostRegisters, wrongLevel, bypassedContext
    }

    let machine: Machine
    var state: Machine.State { machine.state }
    var snapshot: Snapshot { machine.snapshot }
    func hasSameConfiguration(as other: Self) -> Bool { machine.hasSameConfiguration(as: other.machine) }
    func formalProjection(of snapshot: Snapshot) throws -> TLAStateProjection { try machine.formalProjection(of: snapshot) }
    func formalCall(for action: Action) throws -> FormalActionCall { try machine.formalCall(for: action) }
    static var formalPropertyNames: [Property: String] { Machine.formalPropertyNames }
    static var propertyDisplayNames: [Property: String] { Machine.propertyDisplayNames }
    static var checksDeadlock: Bool { Machine.checksDeadlock }
    func assumptionsHold() throws -> Bool { try machine.assumptionsHold() }
    func satisfiesStateConstraint() throws -> Bool { try machine.satisfiesStateConstraint() }
    func fairnessConditions() throws -> [(name: String, isStrong: Bool, matches: @Sendable (Action) -> Bool, changes: (@Sendable (Snapshot, Snapshot) throws -> Bool)?)] {
        try machine.fairnessConditions()
    }
    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<@Sendable (Snapshot, Snapshot) throws -> Bool>] {
        try machine.temporalProperties(checking: checking)
    }
    func violatedInvariants(checking: Set<Property>, atLevel level: Int) throws -> [Property] {
        try machine.violatedInvariants(checking: checking, atLevel: level)
    }
    static var invariantProperties: [Property] { Machine.invariantProperties }
    static var reachabilityProperties: [Property] { Machine.reachabilityProperties }
    static var refinementProperties: [Property] { Machine.refinementProperties }
    func matchedReachabilityProperties(checking: Set<Property>) throws -> [Property] { try machine.matchedReachabilityProperties(checking: checking) }
    func refinementFailures(in graph: inout ReachabilityGraph<Self>, checking: Set<Property>) throws -> [Property: RefinementFailure<Snapshot, Action>] { [:] }
    func initialCheckingRegisters() throws -> CheckingRegisters { CheckingRegisters() }
    func successors() throws -> [(action: Action, machine: Self)] { throw Failure.bypassedContext }
    func actionCandidates() throws -> [Action] { try machine.actionCandidates() }

    func visitSuccessors(for action: Action, checking context: inout CheckingContext<CheckingRegisters>,
                         _ visit: (Self) throws -> Bool) throws -> Bool {
        var found = false
        for successor in try successors(checking: &context) where successor.action == action {
            found = true
            if try !visit(successor.machine) { break }
        }
        return found
    }

    func successors(checking context: inout CheckingContext<CheckingRegisters>) throws -> [(action: Action, machine: Self)] {
        let node = machine.state.node
        let expectedLevel = node == 256 ? 3 : Int.bitWidth - node.leadingZeroBitCount
        guard context.level == expectedLevel else { throw Failure.wrongLevel }
        guard node == 1 || context.registers.visited.contains(1) else { throw Failure.lostRegisters }
        guard context.registers.visited.insert(node).inserted else { throw Failure.lostRegisters }
        return try machine.successors().map { ($0.action, Self(machine: $0.machine)) }
    }

    func visitSuccessors(checking context: inout CheckingContext<CheckingRegisters>,
                         _ visit: (Action, Self) throws -> Bool) throws -> Bool {
        var found = false
        for successor in try successors(checking: &context) {
            found = true
            if try !visit(successor.action, successor.machine) { break }
        }
        return found
    }
}

@TLAModel(.fixture)
enum TraversalSiblingOrder {
    @_FixtureConfiguration struct Configuration {
        @TLADomain(Set<Bool>([false, true])) package let rightFirst: Bool
        @TLADomain(Set<Bool>([false, true])) package let pathLocal: Bool
        @TLADomain(Set<Bool>([false, true])) package let recordInspection: Bool
    }

    @_FixtureState struct State {
        var phase: Int
        var localReady: Bool
    }

    enum Action: String, CaseIterable, Sendable {
        case first, second, inspectRight, finish
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { (checking: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: checking, phase: .value(0), localReady: .value(false))
            let sawRight = checking.checkingRegister(as: Bool.self, initial: false)
            Do(Action.first, when: state.phase == 0) {
                state.phase.set(If(config.rightFirst, then: 2, else: 1))
                state.localReady.set(config.pathLocal && !config.rightFirst)
            }
            Do(Action.second, when: state.phase == 0) {
                state.phase.set(If(config.rightFirst, then: 1, else: 2))
                state.localReady.set(config.pathLocal && config.rightFirst)
            }
            Do(Action.inspectRight, when: state.phase == 2) { state.phase.set(4) }
            Do(Action.finish, when: state.phase == 1) {
                Guard((config.pathLocal && state.localReady) || (!config.pathLocal && sawRight))
                state.phase.set(3)
            }
            ActionConstraint(on: state.phase) { _, after in
                !config.recordInspection || after != 4 || sawRight.set(true)
            }
            Reachable("Finished") { state.phase == 3 }
            Invariant("Nonnegative") { state.phase >= 0 }
            Eventually("Progress", state.phase >= 0)
        }
    }
}

@TLAModel(.fixture)
enum TraversalDepthRead {
    @_FixtureState struct State { var phase: Int = 0 }
    enum Action: String, CaseIterable, Sendable { case advance }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state, checking in
            Do(Action.advance, when: state.phase == 0) {
                Guard(checking.checkingLevel == 1)
                state.phase.set(1)
            }
            Reachable("Advanced") { state.phase == 1 }
        }
    }
}

/// The guard is true in every state where it is evaluated. Only the configuration decides whether it reads the level.
@TLAModel(.fixture)
enum TraversalLevelGuard {
    @_FixtureConfiguration struct Configuration {
        @TLADomain(Set<Bool>([false, true])) package let readsLevel: Bool
    }

    @_FixtureState struct State { var phase: Int }

    enum Action: String, CaseIterable, Sendable { case advance }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { (checking: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: checking, phase: .value(0))
            Do(Action.advance, when: state.phase == 0) {
                Guard(!config.readsLevel || checking.checkingLevel == 1)
                state.phase.set(1)
            }
            Invariant("Bounded") { state.phase <= 1 }
        }
    }
}
