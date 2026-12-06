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

    private enum Step: String, CaseIterable { case next = "Next" }

    package static var spec: TLASpec {
        #spec("Cat") { scope in
            Extends(.naturals)
            let Number_Of_Boxes = scope.parameter(as: Int.self, in: 4...6)
            Assume(Number_Of_Boxes >= 2)
            let Boxes = IntRange(1, through: Number_Of_Boxes)
            let Observed_Boxes = IntRange(2, through: Number_Of_Boxes - 1)
            let cat_box = scope.sharedVar(initiallyIn: Boxes)
            let observed_box = scope.sharedVar(initiallyIn: Observed_Boxes)
            let direction = scope.sharedVar(initiallyIn: SetExpr<Direction>.literal(.left, .right))

            Do(Step.next) {
                With(Boxes) { next in
                    Guard(next == cat_box + 1 || next == cat_box - 1)
                    cat_box.set(next)
                }
                let next_box = If(direction == Direction.right,
                    then: observed_box + 1, else: observed_box - 1)
                If(Observed_Boxes.contains(next_box)) {
                    observed_box.set(next_box)
                } else: {
                    direction.set(If(direction == Direction.right,
                        then: Direction.left, else: Direction.right))
                }
            }
            // Observe_Box is total and deterministic, so Next projected onto
            // cat_box has exactly the Move_Cat relation used by upstream fairness.
            WeakFairnessNext(on: cat_box)

            Invariant("TypeOK") {
                Boxes.contains(cat_box)
                    && Observed_Boxes.contains(observed_box)
                    && SetExpr<Direction>.literal(.left, .right).contains(direction)
            }
            let Victory = Temporal(.eventually(observed_box == cat_box))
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
