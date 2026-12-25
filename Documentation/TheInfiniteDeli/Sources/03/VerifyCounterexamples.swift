import DeliMenu
import SwiftTLA
import SwiftTLATesting
import Testing

@Test func lastReuben() async throws {
    var failure: SwiftTLATesting.CheckReport?
    await withKnownIssue {
        failure = try await #check(StaleDeli.self, configuration: .init(menu: [.reuben]))
    }
    let bad = try #require(failure)
    #expect(bad.claims.values.contains(.violated))
    print("BEGIN stale")
    for line in String(describing: bad).split(separator: "\n", omittingEmptySubsequences: false) { print(line) }
    print("END stale")
}
