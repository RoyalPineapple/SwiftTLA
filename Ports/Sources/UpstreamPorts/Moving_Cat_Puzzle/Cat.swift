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

    package struct Configuration {
        @TLAName("Number_Of_Boxes") package let boxCount: Int
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "Cat") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.naturals)
            Assume(config.boxCount >= 2)
            let boxes = IntRange(1, through: config.boxCount)
            let observedBoxes = IntRange(2, through: config.boxCount - 1)
            let state = State.initially(in: scope,
                catBox: .oneOf(boxes),
                observedBox: .oneOf(observedBoxes),
                direction: .oneOf(SetExpr<Direction>.literal(.left, .right)))

            Do(Action.next) {
                With(boxes) { next in
                    Guard(next == state.catBox + 1 || next == state.catBox - 1)
                    state.catBox.set(next)
                }
                let nextBox = If(state.direction == Direction.right,
                    then: state.observedBox + 1, else: state.observedBox - 1)
                If(observedBoxes.contains(nextBox)) {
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
                boxes.contains(state.catBox)
                    && observedBoxes.contains(state.observedBox)
                    && SetExpr<Direction>.literal(.left, .right).contains(state.direction)
            }
            Temporal("Victory", .eventually(state.observedBox == state.catBox))
        }
    }
}

package enum CatChecks {
    package typealias Run = CatModel.Machine.ValidationScenario

    package static var catEvenBoxes: Run {
        .run("CatEvenBoxes", configuration: .init(boxCount: 6), checking: [.TypeOK, .Victory])
    }

    package static var catOddBoxes: Run {
        .run("CatOddBoxes", configuration: .init(boxCount: 5), checking: [.TypeOK, .Victory])
    }

    package static var apCat: Run {
        .run("APCat", configuration: .init(boxCount: 4), checking: [.TypeOK])
    }

    package static var scenarios: [Run] { [catEvenBoxes, catOddBoxes, apCat] }
}
