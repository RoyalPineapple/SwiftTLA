// TLC evaluates and prints formal values while checking the module’s assumptions.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecifyingSystems/AsynchronousInterface/PrintValues.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("PrintValues") @TLAModel
package struct PrintValuesModel {
    package struct Pets: Hashable, Sendable {
        package let cat: Int
        package let dog: String
    }

    package struct Player: Hashable, Sendable {
        package let game: String
        package let player: String
        package let homers: Int
    }

    @Assumption var printedValues: Bool {
        let pets = Pets(cat: 1, dog: "d")
        let original = Player(game: "baseball", player: "Marris", homers: 61)
        let updated = Player(game: original.game, player: "McGuire", homers: original.homers + 9)
        return printValue(Pair(first: "Three more cats: ", second: pets.cat + 3), returning: true)
            && printValue(Pair(first: "Here's a record: ", second: updated), returning: true)
    }
}

package enum PrintValuesChecks {
    package typealias Run = PrintValuesModel.ValidationScenario

    package static let published: Run = .init(name: "Upstream")
}
