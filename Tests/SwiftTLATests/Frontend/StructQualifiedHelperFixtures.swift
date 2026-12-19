import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct QualifiedHelperCounter {
    let limit: Int
    private(set) var value: Int

    init(limit: Int) {
        self.limit = limit
        value = #anyOf(Self.startingValues(limit))
    }

    static func startingValues(_ limit: Int) -> Set<Int> { Set([1, limit]) }

    static func advanceValue(_ value: Int) -> Int { Self.increment(value) }
    static func increment(_ value: Int) -> Int { value + 1 }

    @TLAName("Advance") @Action mutating func advance() {
        let advanceValue = value
        value = Self.advanceValue(advanceValue)
    }
}
