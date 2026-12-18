import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "PublishedNamedCounter")
struct NamedCounter {
    let start: Int
    private(set) var count: Int

    init(start: Int) {
        self.start = start
        count = start - 1
    }

    @TLAName("Advance") @Action mutating func advance() { count += 1 }
}
