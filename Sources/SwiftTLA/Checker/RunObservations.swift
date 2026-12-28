/// Ordered physical callbacks for one optional concrete follow-up. Neither VIEW identity nor
/// an action/target pair can name a row or one of its occurrences.
package final class RunObservations<Machine: StateMachine>: Sendable {
    package struct Move: Sendable {
        package let action: Machine.Action
        package let next: Machine
        package let inside: Int?
        package let outputs: [TransitionEffectObservation]
        package let answered: Bool
        fileprivate(set) var actionPermitted: Bool?

        /// Plain models store requests on the arrival. For a linked system the batch belongs
        /// to this occurrence alone, even if another move ends at precisely the same snapshot.
        package var said: Bool {
            get throws {
                if next is any ScheduledSystem { return !outputs.isEmpty }
                return try !saysNothing(next)
            }
        }
    }

    package struct Row: Sendable {
        fileprivate let source: Machine
        package fileprivate(set) var moves: [Move]
        package fileprivate(set) var complete: Bool
    }

    package init() {}
    fileprivate let found = Locked(false)
    package var stutters: Bool {
        found.withLock { $0 }
    }
    private let capturedRows = Locked<[Machine.Snapshot: Row]>([:])

    // A concrete state constraint is independent of the action.
    // The primary check can skip it on exact duplicates and on moves excluded by a freeze.
    private let stateAnswers = Locked<[Machine.Snapshot: Bool]>([:])

    func checked(_ machine: Machine, holds: Bool) {
        stateAnswers.withLock { $0[machine.snapshot] = holds }
    }

    func holds(_ machine: Machine) throws -> Bool {
        if let holds = stateAnswers.withLock({ $0[machine.snapshot] }) { return holds }
        let answer = try machine.satisfiesStateConstraint()
        checked(machine, holds: answer)
        return answer
    }

    fileprivate func retain(_ source: Machine, moves: [Move], complete: Bool) {
        let row = Row(source: source, moves: moves, complete: complete)
        capturedRows.withLock { $0[source.snapshot] = row }
    }

    fileprivate var fullyObserved: Bool {
        capturedRows.withLock { $0.values.allSatisfy(\.complete) }
    }

    package func captured(from source: Machine) -> Row? {
        capturedRows.withLock { $0[source.snapshot] }
    }

    /// The caller's Checker requests exactly one row. A prefix cannot establish absence or be
    /// regenerated. A source entirely missing from this run (for instance after a VIEW merge)
    /// goes through the same candidate visitor, without primary run counters.
    package func row(from source: Machine, stopAtStutter: Bool = false) throws -> Row? {
        if captured(from: source) == nil {
            if stopAtStutter && stutters { return nil }
            _ = try ServiceReplyEvidence(recording: self).visit(source) { _ in
                !stopAtStutter || !self.stutters
            }
        }
        guard let row = captured(from: source), row.complete,
              row.source.hasSameConfiguration(as: source) else { return nil }
        return row
    }
}

/// A service reads its answer inside the visitor. Bind the read to the same candidate as the
/// system step and output batch, before the graph coalesces equal states.
package final class ServiceReplyEvidence: Sendable, Equatable {
    package static func == (one: ServiceReplyEvidence, other: ServiceReplyEvidence) -> Bool { one === other }

    private let recording: (any Sendable)?
    private let fullyObserved: @Sendable () -> Bool
    private let found: Locked<Bool>
    let watchesServices: Bool
    private let covered = Locked(false)

    package init() {
        recording = nil
        fullyObserved = { true }
        watchesServices = true
        found = Locked(false)
    }

    package init<Machine: StateMachine>(recording rows: RunObservations<Machine>) {
        recording = rows
        fullyObserved = { rows.fullyObserved }
        watchesServices = Machine.self is any ServiceMachine.Type
        found = rows.found
    }

    func rows<Machine: StateMachine>(for _: Machine.Type) -> RunObservations<Machine>? {
        recording as? RunObservations<Machine>
    }

    package func complete() { covered.withLock { $0 = true } }
    package var answer: Bool? { covered.withLock { $0 } && fullyObserved() ? stutters : nil }
    package var stutters: Bool { found.withLock { $0 } }

    func visit<Machine: StateMachine>(
        _ machine: Machine, _ emit: (MachineStep<Machine>) throws -> Bool
    ) throws -> Bool {
        var enabled = false
        try visit(machine, observe: { event in
            guard case .step(let step) = event else { return (true, nil) }
            enabled = true
            return (try emit(step), nil)
        })
        return enabled
    }

    func visit<Machine: StateMachine>(
        _ machine: Machine,
        observe: (MachineOutcome<Machine>) throws -> (proceed: Bool, permission: Bool?)
    ) throws {
        let rows = rows(for: Machine.self)
        var moves: [RunObservations<Machine>.Move] = []
        var complete = false
        var interrupted = false
        defer { rows?.retain(machine, moves: moves, complete: complete && !interrupted) }
        try machine.visitOutcomes(for: nil) { event in
            if case .step(let step) = event, step.answered, step.successor.snapshot == machine.snapshot,
               step.outputs.isEmpty, try saysNothing(step.successor) {
                found.withLock { $0 = true }
            }
            let decision = try observe(event)
            if rows != nil, case .step(let step) = event {
                moves.append(.init(action: step.action, next: step.successor, inside: step.inside,
                                   outputs: step.outputs, answered: step.answered, actionPermitted: decision.permission))
            }
            interrupted = interrupted || !decision.proceed
            return decision.proceed
        }
        complete = true
    }
}

/// A model of its own keeps its requests on the arrival. Reading the requests does not take the step again.
func saysNothing(_ machine: some StateMachine) throws -> Bool {
    if let member = machine as? any SystemMemberMachine { return try member._systemStep().requests.isEmpty }
    return try machine.describeEffects(arrivingAt: machine.snapshot).isEmpty
}
