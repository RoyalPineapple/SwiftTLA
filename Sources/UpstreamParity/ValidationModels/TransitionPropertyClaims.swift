import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct TransitionPropertyClaims {
    package struct Value: Hashable, Sendable { package let count: Int; package let marker: Int }

    @TLADomain(IntRange(2, through: 3)) package let limit: Int
    package var value: Value = anyOf(Set((0...1).map { count in Value(count: count, marker: 7) }))

    @Action("advance") mutating func advance() throws {
        try require(value.count < limit)
        value = Value(count: value.count + 1, marker: value.marker)
    }

    @Action("stay") mutating func stay() throws {
        try require(value.count == limit)
    }

    @Fairness var progress: FairnessRule<Action> { .weak(.next) }

    @Temporal("increases") var increases: TemporalProperty {
        .alwaysStep(on: value) { before, after in
            1 / (after.count - before.count) > 0 && after.count > before.count
        }
    }

    @Temporal("preservesMarker") var preservesMarker: TemporalProperty {
        .alwaysStep(on: value) { before, after in before.marker == after.marker }
    }

    @Temporal("preservesParity") var preservesParity: TemporalProperty {
        .alwaysStep(on: value.count) { before, after in before % 2 == after % 2 }
    }

    @Temporal("selectedStuttering") var selectedStuttering: TemporalProperty {
        .alwaysStep(on: value.marker) { before, after in before != after }
    }

    @Temporal("composed") var composed: TemporalProperty {
        .conditional(value.count == 0,
            then: .all([
                .alwaysStep(on: value.count + 1) { before, after in after > before },
                .eventually(value.count == limit)
            ]),
            else: .eventually(value.count == 1))
    }
}

extension TransitionPropertyClaims {
    package static func scenarios() throws -> [Machine.ValidationScenario] {
        let properties = Set(Machine.Property.allCases)
        return [
            .run("Two", configuration: try .init(limit: 2), checking: properties, expectingViolations: [.preservesParity]),
            .run("Three", configuration: try .init(limit: 3), checking: properties, expectingViolations: [.preservesParity])
        ]
    }
}
