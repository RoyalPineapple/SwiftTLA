import SwiftTLA
#if canImport(os)
import os
#else
import Synchronization
#endif

/// Terminal demand and real off-path expansion are observed at the producing callback.
struct CounterexampleReplayProbe: StateMachine {
    enum Snapshot: Int, Hashable, Sendable { case root, side, witness, final, outside }
    enum Action: String, Hashable, Sendable { case fork, advance, escape }
    enum Property: Hashable, CaseIterable, Sendable { case unused }
    enum Failure: Error, Equatable { case outsideFrontier, unexpectedEvaluation, rowFailure }
    enum Mode: Equatable, Sendable { case deadlock, outsideSuccessor, failingRow, constrained, interveningFault, terminalFault }

    final class Attempts: Sendable {
        #if canImport(os)
        let issued = OSAllocatedUnfairLock(initialState: [Snapshot]())
        let offPath = OSAllocatedUnfairLock(initialState: 0)
        #else
        let issued = Mutex<[Snapshot]>([])
        let offPath = Mutex(0)
        #endif
    }
    let snapshot: Snapshot
    let mode: Mode
    var attempts = Attempts()
    var offPathAttempts: Int { attempts.offPath.withLock { $0 } }
    var issued: [Snapshot] { attempts.issued.withLock { $0 } }

    static let formalPropertyNames: [Property: String] = [:]
    static let propertyDisplayNames: [Property: String] = [:]
    static let invariantProperties: [Property] = []
    static let reachabilityProperties: [Property] = []
    static let refinementProperties: [Property] = []
    static let checksDeadlock = true

    func hasSameConfiguration(as other: Self) -> Bool { mode == other.mode }
    func assumptionsHold() throws -> Bool { true }
    func satisfiesStateConstraint(reading query: _AuthoredCursor.Query) throws -> Bool {
        if snapshot == .outside { throw Failure.outsideFrontier }
        return true
    }
    static var hasActionConstraint: Bool { true }
    func satisfiesActionConstraint(to successor: Self, reading query: _AuthoredCursor.Query) throws -> Bool {
        mode != .constrained || (successor.snapshot != .side && successor.snapshot != .outside)
    }
    func violatedInvariants(checking: Set<Property>, atLevel level: Int, reading query: _AuthoredCursor.Query) throws -> [Property] { [] }
    func matchedReachabilityProperties(checking: Set<Property>, reading query: _AuthoredCursor.Query) throws -> [Property] { [] }
    func fairnessConditions() throws -> [MachineFairnessCondition<Snapshot, Action>] { [] }
    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<@Sendable (Snapshot, Snapshot) throws -> Bool>] { [:] }
    func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws {}

    func formalProjection(of snapshot: Snapshot) throws -> TLAStateProjection {
        guard let token = TLAStateProjection.Token(validating: "node") else { throw Failure.unexpectedEvaluation }
        return try .init(validating: [.init(token: token, value: .int(snapshot.rawValue))])
    }

    func formalCall(for action: Action) throws -> FormalActionCall { .init(name: action.rawValue) }
    func actionCandidates() throws -> [Action] { throw Failure.unexpectedEvaluation }
    func successors() throws -> [(action: Action, machine: Self)] { throw Failure.unexpectedEvaluation }

    func visitOutcomes(for selected: Action?, resuming cursor: _AuthoredCursor?,
                       _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        let action: Action
        switch snapshot {
        case .root: action = .fork
        case .side, .witness: action = .advance
        case .final: action = .escape
        case .outside: throw Failure.unexpectedEvaluation
        }
        guard selected == nil || selected == action else { return }
        guard try visit(.attempt(action)) else { return }
        func candidate(_ target: Snapshot) throws -> Bool {
            attempts.issued.withLock { $0.append(target) }
            let next = Self(snapshot: target, mode: mode, attempts: attempts)
            return try visit(.step(.init(action: action, successor: next)))
        }
        switch snapshot {
        case .root:
            guard try candidate(.side) else { return }
            if mode == .failingRow { throw Failure.rowFailure }
            _ = try candidate(.witness)
            return
        case .side where mode == .interveningFault:
            guard try candidate(.final) else { return }
            throw Failure.rowFailure
        case .side:
            attempts.offPath.withLock { $0 += 1 }
            return
        case .witness:
            _ = try candidate(.final)
            return
        case .final where mode == .terminalFault:
            guard try candidate(.outside) else { return }
            throw Failure.rowFailure
        case .final:
            guard mode == .outsideSuccessor || mode == .constrained else { return }
            _ = try candidate(.outside)
            return
        case .outside:
            throw Failure.unexpectedEvaluation
        }
    }
}
