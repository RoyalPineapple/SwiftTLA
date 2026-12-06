// A cat moves between boxes while an observer searches for it.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/Moving_Cat_Puzzle/Cat.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/Moving_Cat_Puzzle/Cat.tla and APCat.tla.
@TLAModel
package enum CatModel {
    package enum Direction: String, TLAValueType {
        case left
        case right

        package static var defaultValue: Self { .left }
    }

    package struct State {
        @TLAName("cat_box") package var catBox: Int
        @TLAName("observed_box") package var observedBox: Int
        package var direction: Direction
    }

    package enum Action: String, CaseIterable, Sendable { case next = "Next" }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "Cat") { (scope: SpecificationScope) in
            Extends(.naturals)
            let Number_Of_Boxes = scope.parameter(as: Int.self, in: 4...6)
            Assume(Number_Of_Boxes >= 2)
            let Boxes = IntRange(1, through: Number_Of_Boxes)
            let Observed_Boxes = IntRange(2, through: Number_Of_Boxes - 1)
            let state = State.initially(in: scope,
                catBox: .oneOf(Boxes),
                observedBox: .oneOf(Observed_Boxes),
                direction: .oneOf(SetExpr<Direction>.literal(.left, .right)))

            Do(Action.next) {
                With(Boxes) { next in
                    Guard(next == state.catBox + 1 || next == state.catBox - 1)
                    state.catBox.set(next)
                }
                let nextBox = If(state.direction == Direction.right,
                    then: state.observedBox + 1, else: state.observedBox - 1)
                If(Observed_Boxes.contains(nextBox)) {
                    state.observedBox.set(nextBox)
                } else: {
                    state.direction.set(If(state.direction == Direction.right,
                        then: Direction.left, else: Direction.right))
                }
            }
            // Observe_Box is total and deterministic, so Next projected onto
            // cat_box has exactly the Move_Cat relation used by upstream fairness.
            WeakFairnessNext(on: state.catBox)

            Invariant("TypeOK") {
                Boxes.contains(state.catBox)
                    && Observed_Boxes.contains(state.observedBox)
                    && SetExpr<Direction>.literal(.left, .right).contains(state.direction)
            }
            Temporal("Victory", .eventually(state.observedBox == state.catBox))
        }
    }
}

package enum CatChecks {
    package typealias Run = CatModel.Machine.ValidationScenario

    package static var catEvenBoxes: Run {
        get throws { try .run("CatEvenBoxes", configuration: .init(Number_Of_Boxes: 6), checking: [.TypeOK, .Victory]) }
    }

    package static var catOddBoxes: Run {
        get throws { try .run("CatOddBoxes", configuration: .init(Number_Of_Boxes: 5), checking: [.TypeOK, .Victory]) }
    }

    package static var apCat: Run {
        get throws { try .run("APCat", configuration: .init(Number_Of_Boxes: 4), checking: [.TypeOK]) }
    }

    package static var scenarios: [Run] { get throws { try [catEvenBoxes, catOddBoxes, apCat] } }
}
