@_spi(Checking) @testable import SwiftTLA
import Testing

struct StoredOutputAuditTests {
    @Test func aCompletedTurnCannotPublishItsPreviousBatchThroughOpen() throws {
        var pending = NestedMiddle()
        let first = try #require(pending._turnList.first)
        let took = pending._take(first)
        try #require(took)
        try #require(pending._said == [.heard])
        let start = try _CheckedSubject<NestedMiddle>(configuredWith: .init())
        let stored = try start._systemStored(pending)
        let outcomes = try stored.inputBindings(for: .open)
        try #require(outcomes.count == 1)
        #expect(outcomes[0].requests.isEmpty)
        #expect(try outcomes[0].member._systemModelForStep().opened)
    }
}
