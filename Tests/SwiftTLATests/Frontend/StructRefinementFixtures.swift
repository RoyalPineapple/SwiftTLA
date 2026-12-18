import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct UnitCounter {
    private(set) var count = 0

    @Fair @Action("Increment")
    mutating func increment() throws {
        try require(count < 2)
        count += 1
    }
}

@TLAModel
struct DelayedCounter {
    private(set) var count = 0
    private(set) var pending = false

    @Action("Read") mutating func read() throws {
        try require(!pending && count < 2)
        pending = true
    }

    @Action("Write") mutating func write() throws {
        try require(pending)
        count += 1
        pending = false
    }

    @Refinement var progress: UnitCounter.State { .init(count: count) }

    @Refinement("Steps", behavior: .initialAndNext)
    var steps: UnitCounter.State { UnitCounter.State(count: count) }

    @Refinement("Wrong", behavior: .initialAndNext)
    var wrong: UnitCounter.State { .init(count: count * 2) }
}

@TLAModel
struct BoundedUnitCounter {
    let limit: Int
    private(set) var value = 0

    @Action("Advance") mutating func advance() throws {
        try require(value < limit)
        value += 1
    }
}

@TLAModel
struct ConfiguredProjection {
    let bound: Int
    private(set) var number = 0

    @Action("Tick") mutating func tick() throws {
        try require(number < bound)
        number += 1
    }

    @Refinement("Bound")
    var bounded: (configuration: BoundedUnitCounter.Configuration, state: BoundedUnitCounter.State) {
        (configuration: .init(limit: bound), state: .init(value: number))
    }
}

@TLAModel(refinementTarget: true)
struct PhasedUnitCounter {
    private(set) var count = 0
    @Control private(set) var ready = false

    @Action("Read") mutating func read() throws {
        try require(!ready && count < 2)
        ready = true
    }

    @Action("Write") mutating func write() throws {
        try require(ready)
        ready = false
        count += 1
    }
}

@TLAModel
struct MixedProjectionCounter {
    private(set) var number = 0
    private(set) var pending = false

    @Action("Tick") mutating func tick() throws {
        try require(number < 2)
        if pending { number += 1 }
        pending = !pending
    }

    @Refinement("Plain", behavior: .initialAndNext)
    var plain: UnitCounter.State { .init(count: number) }

    @Refinement("Phased", behavior: .initialAndNext)
    var phased: PhasedUnitCounter.Machine.RefinementState { .init(count: number, ready: pending) }

    @Refinement("OmittedRead", behavior: .initialAndNext)
    var omittedRead: PhasedUnitCounter.Machine.RefinementState { .init(count: number, ready: false) }
}
