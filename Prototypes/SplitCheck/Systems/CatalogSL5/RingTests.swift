import SwiftTLA
import SwiftTLATesting
import Testing

// Catalog SL5 (and SL6, whose complete system is this one). Fixed product must: report the finding EvAll and the stop.
// No pieces: the wall 0|1 holds a link of its own (DESIGN.md "Not split at all"), and the ring needs several walls.

@Test func sl5Full() async throws {
    let report = await observe("SL5 full", { try await #check(NodeZero.self) })
    #expect(report?.outcome == .stopped)
    #expect(report?.claims["eventuallySent"]?.rawValue == "undetermined")
}
