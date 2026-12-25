@testable import CheckFixtures
import SwiftTLA
import SwiftTLATesting
import Testing

/// A model can keep the ids of its copies in records and map values, and the checker tells the orders apart.
struct CopyIdsInStateTests {
    @Test("ids in a list of records and in map values are checked, and each order of arrival is its own state")
    func idsInRecordsAndMaps() async throws {
        let report = try await #check(SeatingHost.self, copies: [\.guests: 2])
        #expect(report.outcome == .held, "\(report)")
        // By hand, with ids A and B. Arrivals: [], [A], [B], [A B], [B A]. Each guest present can be seated, which
        // sets their own `seated` and makes them the last at the table. Arrived alone: 1 state unseated + 1 seated.
        // Two arrived: lastAt is empty (both unseated), or the last one seated, with the other seated or not.
        // [] → 1; [A] → 2; [B] → 2; [A B] → 1 + 2 + 2 = 5; [B A] → 5. Total 15.
        #expect(report.distinctStates == 15, "\(report)")
    }
}
