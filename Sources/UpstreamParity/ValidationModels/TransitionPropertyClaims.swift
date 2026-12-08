import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum TransitionPropertyClaims {
    package struct Value: Hashable, Sendable { package let count: Int; package let marker: Int }

    package struct Configuration {
        @TLADomain(IntRange(2, through: 3)) package let limit: Int
    }

    package struct State {
        package var value: Value
    }

    package enum Action: String, CaseIterable, Sendable {
        case advance
        case stay
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { (scope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: scope,
                value: .oneOf(IntRange(0, through: 1).mapping { count in
                Value.expression(count: count, marker: 7)
            }))

            Do(Action.advance, when: state.value.count < config.limit) {
                Assign(state.value, to: Value.expression(count: state.value.count + 1, marker: state.value.marker))
            }
            Do(Action.stay, when: state.value.count == config.limit) { Assign(state.value, to: state.value) }
            WeakFairnessNext()
            Temporal("increases", .alwaysStep(on: state.value) { before, after in
                1 / (after.count - before.count) > 0 && after.count > before.count
            })
            Temporal("preservesMarker", .alwaysStep(on: state.value) { before, after in before.marker == after.marker })
            let preservesParity = Temporal(.alwaysStep(on: state.value.count) { before, after in before % 2 == after % 2 })
            Temporal("selectedStuttering", .alwaysStep(on: state.value.marker) { before, after in before != after })
            Temporal("composed", .conditional(state.value.count == 0,
                then: .all([
                    .alwaysStep(on: state.value.count + 1) { before, after in after > before },
                    .eventually(state.value.count == config.limit)
                ]),
                else: .eventually(state.value.count == 1)))
            let Two = SwiftTLA.Validation { Bind(config.limit, to: 2) }.expect(preservesParity, .violated)
            Two
            let Three = SwiftTLA.Validation { Bind(config.limit, to: 3) }.expect(preservesParity, .violated)
            Three
        }
    }
}
