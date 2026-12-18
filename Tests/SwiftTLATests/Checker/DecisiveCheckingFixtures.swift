import SwiftTLA
import SwiftTLAMacros

/// The counter starts at `start`. Without `unbounded` it stops at 2; `jump` reaches 2 from 0 in one step.
@TLAModel
struct DecisiveCounter {
    @TLADomain(IntRange(0, through: 3)) let start: Int
    let unbounded: Bool

    private(set) var value: Int

    init(start: Int, unbounded: Bool) {
        self.start = start
        self.unbounded = unbounded
        value = start
    }

    @Action("advance") mutating func advance() throws {
        try require(unbounded || value < 2)
        value += 1
    }

    @Action("jump") mutating func jump() throws {
        try require(value == 0)
        value = 2
    }

    @Invariant("belowThree") var belowThree: Bool { value < 3 }
    @Temporal("nonnegative") var nonnegative: TemporalProperty { .always(value >= 0) }

    static func scenarios() throws -> [Machine.ValidationScenario] {
        let properties = Set(Machine.Property.allCases)
        return [
            .run("infinite", label: "Infinite", configuration: try .init(start: 0, unbounded: true),
                 checking: properties, expectingViolations: [.belowThree]),
            .run("initialViolation", label: "Initial violation", configuration: try .init(start: 3, unbounded: true),
                 checking: properties, expectingViolations: [.belowThree]),
            .run("deadlock", label: "Deadlock", configuration: try .init(start: 0, unbounded: false),
                 checking: properties, deadlock: .violated),
            .run("exhaustive", label: "Exhaustive", configuration: try .init(start: 0, unbounded: false),
                 checking: properties, deadlock: nil)
        ]
    }
}

/// The counter climbs without end; the constraint stops the search at 2, the first value that breaks `belowTwo`.
@TLAModel
struct DecisiveConstraintCounter {
    private(set) var value: Int = 0

    @Action("advance") mutating func advance() {
        value += 1
    }

    @Constraint var withinBoundary: Bool { value < 2 }

    @Invariant("belowTwo") var belowTwo: Bool { value < 2 }

    static func scenarios() throws -> [Machine.ValidationScenario] {
        [.run("boundary", label: "Boundary", checking: Set(Machine.Property.allCases), expectingViolations: [.belowTwo])]
    }
}
