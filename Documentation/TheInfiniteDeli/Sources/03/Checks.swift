import DeliMenu
import SwiftTLA
import SwiftTLATesting
import Testing

@Test func oversell() async throws {
    let report = try await #check(UnreservedDeli.self, claims: \.enoughReubens, failing: \.enoughReubens)
    print("BEGIN before\n\(report)\nEND before")
}
