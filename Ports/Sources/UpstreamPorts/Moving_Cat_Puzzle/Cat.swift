// A cat moves between boxes while an observer searches for it.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/Moving_Cat_Puzzle/Cat.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/Moving_Cat_Puzzle/Cat.tla and APCat.tla.
@TLAName("Cat") @TLAModel
package struct CatModel {
    package enum Direction: String, CaseIterable {
        case left
        case right
    }

    @TLAName("Number_Of_Boxes") package let boxCount: Int
    @TLAName("cat_box") private(set) package var catBox: Int
    @TLAName("observed_box") private(set) package var observedBox: Int
    private(set) package var direction: Direction

    var boxes: ClosedRange<Int> { 1...boxCount }
    var observedBoxes: ClosedRange<Int> { 2...(boxCount - 1) }

    init(boxCount: Int) {
        self.boxCount = boxCount
        catBox = #anyOf(1...boxCount)
        observedBox = #anyOf(2...(boxCount - 1))
        direction = #anyOf(Direction.allCases)
    }

    @Assumption var enoughBoxes: Bool { boxCount >= 2 }

    @TLAName("Next") @Action mutating func next() throws {
        let destination = try #oneOf(boxes)
        try #when(destination == catBox + 1 || destination == catBox - 1)
        catBox = destination

        let nextBox = direction == Direction.right ? observedBox + 1 : observedBox - 1
        if observedBoxes.contains(nextBox) {
            observedBox = nextBox
        } else {
            direction = direction == Direction.right ? Direction.left : Direction.right
        }
    }

    // The observer's move is total, so projecting Next onto cat_box gives Move_Cat.
    @Fairness var moveCat: FairnessRule<Action> { .weak(.next, on: catBox) }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        boxes.contains(catBox) && observedBoxes.contains(observedBox)
            && Direction.allCases.contains(direction)
    }

    @TLAName("Victory") @Temporal var victory: TemporalProperty { .eventually(observedBox == catBox) }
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
