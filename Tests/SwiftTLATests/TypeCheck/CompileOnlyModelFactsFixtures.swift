import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct CompileOnlyModelFacts {
    typealias _swiftTLACheckStorage = Swift.Bool

    private(set) var count: Int = 0
    private(set) var ready: Bool = true
    private(set) var seen: Set<Int> = [0]
    private(set) var result: Int = 0

    @Action("tick") mutating func tick() throws {
        try require(ready)
        count += 1
        seen.insert(count)
        result = count
        ready = count < 3
    }

    @Action("supplied") mutating func supplied() {
        let count = 7
        seen.insert(count)
    }
}
