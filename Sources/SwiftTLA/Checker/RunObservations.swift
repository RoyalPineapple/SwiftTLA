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
        !observations.observed.mayDependOnTraversal && found.withLock { $0 }
    }
    let observations = CheckingContextObservations()
    private let capturedRows = Locked<[Machine.Snapshot: Row]>([:])

    // A concrete state constraint is independent of the action and has no checking bank.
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

    /// The callback order and admission order are identical even for buffered action constraints.
    /// A finding can cut off admission after the generator already supplied the whole row.
    func admitted(from source: Machine, permissions: [Bool]) {
        capturedRows.withLock { rows in
            guard let count = rows[source.snapshot]?.moves.count else { return }
            if permissions.count != count { rows[source.snapshot]?.complete = false }
            for index in 0..<min(count, permissions.count) {
                rows[source.snapshot]?.moves[index].actionPermitted = permissions[index]
            }
        }
    }

    fileprivate func retain(_ source: Machine, moves: [Move], complete: Bool) {
        let row = Row(source: source, moves: moves, complete: complete)
        capturedRows.withLock { $0[source.snapshot] = row }
    }

    fileprivate var fullyObserved: Bool {
        !observations.observed.mayDependOnTraversal && capturedRows.withLock { $0.values.allSatisfy(\.complete) }
    }

    package func captured(from source: Machine) -> Row? {
        capturedRows.withLock { $0[source.snapshot] }
    }

    /// The caller's Checker requests exactly one row. A prefix cannot establish absence or be
    /// regenerated. A source entirely missing from this run (for instance after a VIEW merge)
    /// goes through the same candidate visitor, with its own register bank and no run counters.
    package func row(from source: Machine, stopAtStutter: Bool = false) throws -> Row? {
        guard !observations.observed.mayDependOnTraversal else { return nil }
        if captured(from: source) == nil {
            if stopAtStutter && stutters { return nil }
            var context = CheckingContext(registers: try source.initialCheckingRegisters(), observations: observations)
            _ = try ServiceReplyEvidence(recording: self).visit(source, checking: &context, { _, _ in
                !self.observations.observed.mayDependOnTraversal && (!stopAtStutter || !self.stutters)
            },
                onEvaluationFailure: { action, reason in throw MachineActionEvaluationFailure(action: action, reason: reason) })
        }
        guard !observations.observed.mayDependOnTraversal, let row = captured(from: source), row.complete,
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
        _ machine: Machine, checking context: inout CheckingContext<Machine.CheckingRegisters>,
        _ emit: (Machine.Action, Machine) throws -> Bool,
        onEvaluationFailure: (Machine.Action, NativeMachineEvaluationError) throws -> Bool
    ) throws -> Bool {
        let rows = rows(for: Machine.self)
        let reads = watchesServices ? Locked<ServiceReads.Attempt?>(nil) : nil
        let previous = context.linkedStepRecorder
        let linked = rows != nil && machine is any ScheduledSystem
            ? Locked<(Int?, [TransitionEffectObservation])?>(nil) : nil
        if let linked {
            context.linkedStepRecorder = { inside, outputs in
                previous?(inside, outputs)
                linked.withLock { $0 = (inside, outputs) }
            }
        }
        defer { context.linkedStepRecorder = previous }
        var moves: [RunObservations<Machine>.Move] = []
        var complete = false
        var interrupted = false
        defer { rows?.retain(machine, moves: moves, complete: complete && !interrupted) }
        let enabled = try ServiceReads.$current.withValue(reads) {
            try machine.visitValidationOutcomes(checking: &context, { action, next in
                let answered = reads?.withLock { attempt in
                    defer { attempt = nil }
                    return attempt?.isCurrent == true
                } == true
                let step = linked?.withLock { batch in
                    defer { batch = nil }
                    return batch
                }
                if linked != nil && step == nil { interrupted = true }
                let candidate = RunObservations<Machine>.Move(action: action, next: next, inside: step?.0,
                                                              outputs: step?.1 ?? [], answered: answered)
                if rows != nil { moves.append(candidate) }
                if answered, next.snapshot == machine.snapshot, try !candidate.said {
                    found.withLock { $0 = true }
                }
                let proceed = try emit(action, next)
                if !proceed { interrupted = true }
                return proceed
            }, onEvaluationFailure: { action, reason in
                reads?.withLock { $0 = nil }
                linked?.withLock { $0 = nil }
                interrupted = true
                return try onEvaluationFailure(action, reason)
            })
        }
        complete = true
        return enabled
    }
}

/// A model of its own keeps its requests on the arrival. Reading the requests does not take the step again.
func saysNothing(_ machine: some StateMachine) throws -> Bool {
    if let member = machine as? any SystemMemberMachine { return try member._systemStep().requests.isEmpty }
    return try machine.describeEffects(arrivingAt: machine.snapshot).isEmpty
}
