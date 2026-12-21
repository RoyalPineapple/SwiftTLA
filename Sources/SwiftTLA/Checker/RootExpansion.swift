extension CheckRequest {
    /// A wired root has independent source contexts. The child process uses
    /// the same condition to protect speculative visits against Swift traps.
    package var expandsSystemSources: Bool { Machine.self is any LinkedProvider.Type && !usesView }
}

/// SystemMachine has no cross-source checking registers. Workers can evaluate
/// its existing visitor over the current layer while ExplorationControl remains
/// the sole owner of admission, source order and the next layer.
struct RootExpansion: Sendable {
    let team: LinkedPreparation
    let observe: (@Sendable (Int, Bool) -> Void)?

    init(workers: Int = 1, observe: (@Sendable (Int, Bool) -> Void)? = nil) {
        team = LinkedPreparation(workers: workers)
        self.observe = observe
    }

    /// Keep a source's callback order, including a throw after earlier outcomes.
    /// No worker can mutate the search, report, or capture of another source.
    struct Row<M: StateMachine>: Sendable {
        typealias Step = (Int?, [TransitionEffectObservation])
        struct Event: Sendable {
            let action: M.Action
            let outcome: Result<M, NativeMachineEvaluationError>
            let step: Step?
            let rejections: Int
        }
        let events: [Event]
        let end: Result<Bool, any Error>
        let rejections: Int

        init(_ machine: M, level: Int, capture: Bool, stopsOnFailure: Bool) {
            let observations = CheckingContextObservations()
            let step = ArrivalCheckingRegisters<Step?>(nil)
            var buffer: [Event] = []
            end = Result {
                var context = CheckingContext(registers: try machine.initialCheckingRegisters(), observations: observations, level: level)
                if capture { context.linkedStepRecorder = { step.record(($0, $1)) } }
                return try machine.visitValidationOutcomes(checking: &context, { action, next in
                    try LinkedPreparation.checkCancellation()
                    buffer.append(Event(action: action, outcome: .success(next), step: capture ? step.current : nil,
                                        rejections: observations.queueCapacityRejections))
                    return true
                }, onEvaluationFailure: { action, error in
                    buffer.append(Event(action: action, outcome: .failure(error), step: nil,
                                        rejections: observations.queueCapacityRejections))
                    return !stopsOnFailure
                })
            }
            events = buffer
            rejections = observations.queueCapacityRejections
        }

        /// A failed evaluation is not evidence that no move exists.
        func isStopped(_ source: M) throws -> Bool {
            try LinkedPreparation.checkCancellation()
            guard events.isEmpty, case .success(false) = end else { return false }
            return try source._isStopped(hasSuccessor: false)
        }

        func deliver(to context: inout CheckingContext<M.CheckingRegisters>,
                     visit: (M.Action, M) throws -> Bool,
                     failure: (M.Action, NativeMachineEvaluationError) throws -> Bool) throws -> Bool {
            var counted = 0
            var found = false
            for event in events {
                try LinkedPreparation.checkCancellation()
                context._recordQueueCapacityRejections(event.rejections - counted)
                counted = event.rejections
                switch event.outcome {
                case .success(let machine):
                    if let step = event.step { context.linkedStepRecorder?(step.0, step.1) }
                    found = true
                    if try !visit(event.action, machine) { return true }
                case .failure(let reason):
                    if try !failure(event.action, reason) { return found }
                }
            }
            context._recordQueueCapacityRejections(rejections - counted)
            return try end.get()
        }
    }

    func expand<M: StateMachine>(_ sources: [(Int, M)], level: Int, capture: Bool, stopsOnFailure: Bool) throws -> [Row<M>] {
        try team.map(sources) { id, machine in
            observe?(id, true)
            defer { observe?(id, false) }
            return Row(machine, level: level, capture: capture, stopsOnFailure: stopsOnFailure)
        }
    }
}
