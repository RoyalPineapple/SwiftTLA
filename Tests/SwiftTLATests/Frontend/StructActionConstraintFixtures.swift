import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct StructTransitionCounter {
    private(set) var count = 0
    private(set) var flipped = false
    var observation: Pair<Int, Bool> { Pair(first: count, second: flipped) }

    @TLAName("Advance") @Action mutating func advance() throws {
        try require(count < 2)
        count += 1
        flipped = !flipped
    }

    @TLAName("Stay") @Action mutating func stay() throws { try require(count == 1) }

    @SwiftTLAMacros.ActionConstraint(on: \Self.observation)
    func permits(_ before: Pair<Int, Bool>, _ after: Pair<Int, Bool>) -> Bool {
        let advanced = after.first == before.first + 1
        return advanced && before.second != after.second && after.first < 2
    }
}
