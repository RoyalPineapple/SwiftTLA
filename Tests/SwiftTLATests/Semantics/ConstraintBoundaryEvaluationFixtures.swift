import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct BoundaryDivision {
    private(set) var x: Int = 0
    private(set) var y: Int = 0

    @Action mutating func inc() { x += 1 }
    @Action mutating func divide() { y = 10 / (3 - x) }

    @Constraint var admitted: Bool { x < 3 }
}

@TLAModel
struct DivisionAdmission {
    @TLADomain(Set<Int>([2, 3, 4])) let stateLimit: Int
    let limitActions: Bool
    let guardDivision: Bool

    private(set) var x: Int = 0
    private(set) var y: Int = 0

    @Action mutating func inc() { x += 1 }

    @Action mutating func divide() throws {
        try require(!guardDivision || (x != 3 && 10 / (3 - x) >= 0))
        y = 10 / (3 - x)
    }

    @Constraint var admitted: Bool { x < stateLimit }

    @SwiftTLAMacros.ActionConstraint(on: \Self.x)
    func admittedStep(before: Int, after: Int) -> Bool { !limitActions || after < 3 }

    @TLAName("BeforeZeroDivisor") @Invariant var beforeZeroDivisor: Bool { x < 3 }
}

@TLAModel
struct TemporalSafetyAtBoundary {
    private(set) var x: Int = 0

    @Fair @Action mutating func inc() { x += 1 }

    @Constraint var admitted: Bool { x < 3 }
    @TLAName("BoundedState") @Temporal var boundedState: TemporalProperty { .always(x < 3) }
    @TLAName("BoundedStep") @Temporal var boundedStep: TemporalProperty {
        .alwaysStep(on: x) { before, after in after < 3 }
    }
}

@TLAModel
struct BoundaryProbeBeforeStop {
    private(set) var x: Int = 0

    @Action mutating func probe() throws {
        try require(x == 0)
        x = 1
    }

    @Action mutating func step() throws {
        try require(x == 0)
        x = 2
    }

    @Constraint var admitted: Bool { x != 1 }
    @TLAName("BoundarySafe") @Temporal var boundarySafe: TemporalProperty { .always(x != 1) }
    @TLAName("NoTwo") @Invariant var noTwo: Bool { x != 2 }
}
