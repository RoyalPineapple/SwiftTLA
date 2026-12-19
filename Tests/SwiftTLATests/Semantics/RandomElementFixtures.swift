import SwiftTLA
import SwiftTLAMacros

@TLAName("CheckingLevelRandomElement") @TLAModel
struct CheckingLevelRandomElementModel {
    private(set) var value: Int = 0

    @Action mutating func advance() throws {
        try #when(randomElement(from: Set(1...Checking.level)) == 1)
        value = value + 1
    }
}

/// Steps through the author's method: `randomElement` and `printValue` run as Swift under the checker.
@TLAName("AuthoredRandomElement") @TLAModel
struct AuthoredRandomElementModel {
    private(set) var chosen: Int = 0
    private(set) var drawn: Int = 0

    @Action mutating func draw() throws {
        try #when(chosen == 0)
        let choice = try #oneOf(1...2)
        try #when(printValue(choice))
        chosen = choice
        drawn = randomElement(from: Set(10...19))
    }
}
