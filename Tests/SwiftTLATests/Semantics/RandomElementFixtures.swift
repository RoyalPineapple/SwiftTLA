import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "CheckingLevelRandomElement")
struct CheckingLevelRandomElementModel {
    private(set) var value: Int = 0

    @Action("advance") mutating func advance() throws {
        try require(randomElement(from: Set(1...Checking.level)) == 1)
        value = value + 1
    }
}

/// Steps through the author's method: `randomElement` and `printValue` run as Swift under the checker.
@TLAModel(named: "AuthoredRandomElement")
struct AuthoredRandomElementModel {
    private(set) var chosen: Int = 0
    private(set) var drawn: Int = 0

    @Action("draw") mutating func draw() throws {
        try require(chosen == 0)
        let choice = try oneOf(1...2)
        try require(printValue(choice))
        chosen = choice
        drawn = randomElement(from: Set(10...19))
    }
}
