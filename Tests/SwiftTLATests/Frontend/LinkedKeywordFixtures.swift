import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct LinkedKeywordService {
    private(set) var consumed = 0

    @TLAName("RecordSample")
    @Action mutating func `switch`(@In(1...2) _ `amount`: Int, @In(3...4) by renamed: Int) -> Int {
        consumed += `amount` + renamed
        return consumed
    }
}

@TLAModel
struct LinkedKeywordCaller {
    @Linked var endpoint = LinkedKeywordService()
    private(set) var recorded = 0
    private(set) var answered = false

    @Process private mutating func read() async throws {
        recorded = try await endpoint.`switch`(2, by: 4)
        answered = true
    }

    @Invariant var consistent: Bool { answered ? recorded == 6 : recorded == 0 }
}
