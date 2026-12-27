import SwiftTLA
import SwiftTLAMacros

// Refinement with fairness on the abstract side. Each concrete model maps onto an abstract model whose `finish` is
// fair, so refining it means every behavior of the concrete model, read through the mapping, finishes as the abstract
// fairness demands. Worked by hand below and checked with TLC on the exported modules.

/// `finish` sets `done`, weakly fair: every behavior finishes.
@TLAModel
struct AbstractFinish {
    private(set) var done = false

    @Fair @Action mutating func finish() throws {
        try #when(!done)
        done = true
    }
}

/// Finishes the same way, as fair. By hand: every behavior finishes, so `refines` holds.
@TLAModel
struct RefinedFinish {
    private(set) var done = false

    @Fair @Action mutating func finish() throws {
        try #when(!done)
        done = true
    }

    @Refinement var refines: AbstractFinish { AbstractFinish(done: done) }
}

/// `toggle` is fair and `finish` is not. By hand: the behavior that toggles for ever keeps the abstract `finish`
/// enabled and never takes it, a loop the concrete model allows and the abstract fairness forbids: `refines` is broken.
@TLAModel
struct RefinedFinishUnfair {
    private(set) var phase = 0
    private(set) var done = false

    @Fair @Action mutating func toggle() throws {
        try #when(!done)
        phase = 1 - phase
    }

    @Action mutating func finish() throws {
        try #when(!done)
        done = true
    }

    @Refinement var refines: AbstractFinish { AbstractFinish(done: done) }
}

/// As `RefinedFinishUnfair` with `finish` fair. By hand: `finish` stays enabled through the toggling, so the
/// concrete fairness takes it: `refines` holds, and only because the concrete model is fair too.
@TLAModel
struct RefinedFinishFair {
    private(set) var phase = 0
    private(set) var done = false

    @Fair @Action mutating func toggle() throws {
        try #when(!done)
        phase = 1 - phase
    }

    @Fair @Action mutating func finish() throws {
        try #when(!done)
        done = true
    }

    @Refinement var refines: AbstractFinish { AbstractFinish(done: done) }
}

/// `finish` works only at phase 0 and is strongly fair; `toggle` flips the phase until then.
@TLAModel
struct AbstractStrongFinish {
    private(set) var phase = 0
    private(set) var done = false

    @Action mutating func toggle() throws {
        try #when(!done)
        phase = 1 - phase
    }

    @Fair(.strong) @Action mutating func finish() throws {
        try #when(phase == 0 && !done)
        done = true
    }
}

/// The same steps with `finish` only weakly fair. By hand: the toggling loop turns `finish` on every other state,
/// which weak fairness allows to go untaken and strong fairness does not: `refines` is broken.
@TLAModel
struct RefinedStrongByWeak {
    private(set) var phase = 0
    private(set) var done = false

    @Fair @Action mutating func toggle() throws {
        try #when(!done)
        phase = 1 - phase
    }

    @Fair @Action mutating func finish() throws {
        try #when(phase == 0 && !done)
        done = true
    }

    @Refinement var refines: AbstractStrongFinish { AbstractStrongFinish(phase: phase, done: done) }
}

/// As `RefinedStrongByWeak` with `finish` strongly fair. By hand: `refines` holds.
@TLAModel
struct RefinedStrongByStrong {
    private(set) var phase = 0
    private(set) var done = false

    @Fair @Action mutating func toggle() throws {
        try #when(!done)
        phase = 1 - phase
    }

    @Fair(.strong) @Action mutating func finish() throws {
        try #when(phase == 0 && !done)
        done = true
    }

    @Refinement var refines: AbstractStrongFinish { AbstractStrongFinish(phase: phase, done: done) }
}

/// Counts up by one, to 5.
@TLAModel
struct AbstractUnitSteps {
    private(set) var n = 0

    @Action mutating func up() throws {
        try #when(n < 5)
        n += 1
    }
}

/// Counts up by one, except from 1, where it jumps to 3; the constraint keeps the search at 0 and 1. By hand: the
/// jump is a step of the behavior even though the search does not go on from 3, and the abstract model has no such
/// step, so `refines` is violated (review of PR 696, F2: a turned-away step never checked).
@TLAModel
struct PlantedConstrainedRefinement {
    private(set) var n = 0

    @Action mutating func up() throws {
        try #when(n < 5 && n != 1)
        n += 1
    }

    @Action mutating func jump() throws {
        try #when(n == 1)
        n = 3
    }

    @Constraint var small: Bool { n <= 1 }
    @Refinement var refines: AbstractUnitSteps { AbstractUnitSteps(n: n) }
}

/// Jumps from 0 to 2, seen through a view that shows nothing. By hand: the jump is no step of the abstract model, so
/// `refines` is violated; under the view the jump lands on the state it left (review of PR 696, F2 with a view).
@TLAModel
struct PlantedViewRefinement {
    private(set) var n = 0

    @Action mutating func jump() throws {
        try #when(n == 0)
        n = 2
    }

    @Refinement var refines: AbstractUnitSteps { AbstractUnitSteps(n: n) }
    @StateView var nothing: Int { 0 }
}
