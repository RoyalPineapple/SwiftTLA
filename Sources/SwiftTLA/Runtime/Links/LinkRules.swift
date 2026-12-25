// The decisions a running system of linked models makes, each a rule of a checked engine model. The actors' code is
// specialized for each model, so it may only call what the library exports for inlining; these are the doors it
// calls through. Each is a plain call of the engine model's generated rule, and decides nothing itself.

/// Whether a link takes a step's messages: `AdmissionRules.admitsBatch`, the rule the check and the export use.
@usableFromInline func linkAdmits(before: Int, after: Int, capacity: Int) -> Bool {
    AdmissionRules.admitsBatch(before: before, after: after, capacity: capacity)
}

/// Every step of an actor in the order it tries them: round robin from the one after the step that ran last, or, for
/// `@Fair(.strong)`, the one that ran longest ago first (`SystemScheduling.tryingOrder`).
@usableFromInline func linkTryingOrder(_ order: [Int], oldestFirst: Bool) -> [Int] {
    SystemScheduling.tryingOrder(order: order, oldestFirst: oldestFirst)
}

/// The step round robin tries `offset`-th (from 0) of `count`, after `last` ran (`SystemScheduling.roundRobinStep`).
@usableFromInline func linkRoundRobinStep(last: Int, offset: Int, count: Int) -> Int {
    SystemScheduling.roundRobinStep(last: last, offset: offset, count: count)
}

/// `order` after `step` ran (`SystemScheduling.afterRunning`).
@usableFromInline func linkAfterRunning(_ step: Int, in order: [Int]) -> [Int] {
    SystemScheduling.afterRunning(step, in: order)
}

/// The step budget (`SystemScheduling.maximumInsideSteps`).
@usableFromInline func linkMaximumSteps() -> Int { SystemScheduling.maximumInsideSteps() }

/// Whether a system that has taken `taken` steps since it was last quiet may take another
/// (`SystemScheduling.continuesRun`).
@usableFromInline func linkContinues(taken: Int) -> Bool { SystemScheduling.continuesRun(taken: taken, guarded: true) }
