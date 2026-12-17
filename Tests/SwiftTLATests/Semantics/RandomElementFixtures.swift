import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "CheckingLevelRandomElement")
struct CheckingLevelRandomElementModel {
    var value: Int = 0

    @Action("advance") mutating func advance() throws {
        try require(randomElement(from: Set(1...Checking.level)) == 1)
        value = value + 1
    }
}
