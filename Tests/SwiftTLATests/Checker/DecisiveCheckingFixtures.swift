import SwiftTLA
import SwiftTLAMacros

/// The counter starts at `start`. Without `unbounded` it stops at 2; `jump` reaches 2 from 0 in one step.
@TLAModel
struct DecisiveCounter {
    let start: Int
    let unbounded: Bool

    private(set) var value: Int

    init(start: Int, unbounded: Bool) {
        self.start = start
        self.unbounded = unbounded
        value = start
    }

    @Action mutating func advance() throws {
        try #when(unbounded || value < 2)
        value += 1
    }

    @Action mutating func jump() throws {
        try #when(value == 0)
        value = 2
    }

    @Invariant var belowThree: Bool { value < 3 }
    @Temporal var nonnegative: TemporalProperty { .always(value >= 0) }
}

extension DecisiveCounter {
    static func scenarios() throws -> [CheckRequest<Machine>] {
        let properties = Set(Machine.Property.allCases)
        return [
            .init("infinite", label: "Infinite", configuration: .init(start: 0, unbounded: true),
                 checking: properties, expectingViolations: [.belowThree]),
            .init("initialViolation", label: "Initial violation", configuration: .init(start: 3, unbounded: true),
                 checking: properties, expectingViolations: [.belowThree]),
            .init("deadlock", label: "Deadlock", configuration: .init(start: 0, unbounded: false),
                 checking: properties, deadlock: .violated),
            .init("exhaustive", label: "Exhaustive", configuration: .init(start: 0, unbounded: false),
                 checking: properties, deadlock: nil)
        ]
    }
}

/// The counter climbs without end; the constraint stops the search at 2, the first value that breaks `belowTwo`.
@TLAModel
struct DecisiveConstraintCounter {
    private(set) var value: Int = 0

    @Action mutating func advance() {
        value += 1
    }

    @Constraint var withinBoundary: Bool { value < 2 }

    @Invariant var belowTwo: Bool { value < 2 }
}

extension DecisiveConstraintCounter {
    static func scenarios() throws -> [CheckRequest<Machine>] {
        [.init("boundary", label: "Boundary", checking: Set(Machine.Property.allCases), expectingViolations: [.belowTwo])]
    }
}
