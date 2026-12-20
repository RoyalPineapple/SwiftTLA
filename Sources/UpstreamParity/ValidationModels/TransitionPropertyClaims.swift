import SwiftTLA
import SwiftTLAMacros

@Fair
@TLAModel
package struct TransitionPropertyClaims {
    package struct Value: Hashable, Sendable { package let count: Int; package let marker: Int }

    package let limit: Int
    private(set) package var value: Value = #anyOf(Set((0...1).map { count in Value(count: count, marker: 7) }))

    @Action mutating func advance() throws {
        try #when(value.count < limit)
        value = Value(count: value.count + 1, marker: value.marker)
    }

    @Action mutating func stay() throws {
        try #when(value.count == limit)
    }

    @Temporal var increases: TemporalProperty {
        .alwaysStep(on: value) { before, after in
            1 / (after.count - before.count) > 0 && after.count > before.count
        }
    }

    @Temporal var preservesMarker: TemporalProperty {
        .alwaysStep(on: value) { before, after in before.marker == after.marker }
    }

    @Temporal var preservesParity: TemporalProperty {
        .alwaysStep(on: value.count) { before, after in before % 2 == after % 2 }
    }

    @Temporal var selectedStuttering: TemporalProperty {
        .alwaysStep(on: value.marker) { before, after in before != after }
    }

    @Temporal var composed: TemporalProperty {
        .conditional(value.count == 0,
            then: .alwaysStep(on: value.count + 1) { before, after in after > before },
            else: .eventually(value.count == 1))
    }

    @Temporal var reachesLimitFromZero: TemporalProperty {
        .conditional(value.count == 0, then: .eventually(value.count == limit), else: .always(true))
    }
}

extension TransitionPropertyClaims {
    package static func scenarios() throws -> [CheckRequest<Machine>] {
        let properties = Set(Machine.Property.allCases)
        return [
            .init("Two", configuration: .init(limit: 2), checking: properties, expectingViolations: [.preservesParity]),
            .init("Three", configuration: .init(limit: 3), checking: properties, expectingViolations: [.preservesParity])
        ]
    }
}
