import CheckFixtures
import SwiftTLATesting
import Testing

@Suite("An action's @In range may read the state")
struct ActionDomainReadingStateTests {
    /// By hand, as TLC reads `\E n \in 0..count`: 0 reaches 1; 1 reaches 2 and 3; 2 reaches 3, 4 and 5; 3, 4 and 5 reset
    /// to 0. Six states. A range fixed at the starting state (`0...0`) would reach only 0 to 3.
    @Test("the range is read in the state each step starts from")
    func readsTheCurrentState() async throws {
        let report = try await #check(ActionDomainReadingState.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 6)
    }
}
