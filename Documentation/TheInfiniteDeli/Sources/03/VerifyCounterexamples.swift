import DeliMenu
import SwiftTLATesting
import Testing

@Test func lastReuben() async throws {
    var failure: CheckReport?
    await withKnownIssue {
        failure = try await #check(StaleTill.self, configuration: .init(menu: [.reuben]))
    }
    let bad = try #require(failure)
    #expect(bad.claims.values.contains(.violated))
    print("BEGIN stale\n\(bad)\nEND stale")
}
