import Foundation
@testable import SwiftTLA
import Testing

struct OwnedCallerHallTests {
    /// The gate test exports this same source and compares its labelled graph
    /// with the held oracle. Exercise every remove and stale return natively.
    @Test func aReopenedCallerCannotReceiveItsOldAnswer() throws {
        let starts = try OwnedCallerHall.Interleaving.initialMachines(copies: ["callers": 2])
        let graph = try ReachabilityGraph(initialMachines: starts, maximumStates: 118)
        let file = ShapeFiles.tests.deletingLastPathComponent().appendingPathComponent("Fixtures/ComposedGraphs/OwnedCallerHall.graph")
        let rows = Set(try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init))
        let actual = try StrictShapeGraph(graph, callerType: String(describing: HallCaller.self))
        let oracle = try StrictShapeGraph(held: rows, detail: .contents)
        #expect(graph.stateCount == 117)
        #expect(graph.edgeCount == 302)
        if let mismatch = actual.mismatch(with: oracle) { Issue.record("\(mismatch)") }

        var requests = 0, answers = 0, retired = 0, reopened = 0
        try graph.forEachEdge { from, action, to in
            let messages = from.queues.flatMap(\.pending)
            let before = from.members.flatMap(\.copies)
            let after = to.members.flatMap(\.copies)
            for copy in before where action == .close(id: MemberID<HallCaller>(number: copy.number)) {
                #expect(!after.contains { $0.number == copy.number })
                for message in messages where message.address?.copy == copy.number && message.address?.retired == false {
                    let lease = try #require(message.lease)
                    #expect(from.leases.disposition(lease) == .resume)
                    #expect(to.leases.disposition(lease) == .retire)
                    if message.baseName == "_return_issue" { answers += 1 } else { requests += 1 }
                }
            }
            guard let reply = messages.first(where: { $0.baseName == "_return_issue" && $0.address?.retired == true }) else { return }
            let lease = try #require(reply.lease)
            #expect(from.leases.disposition(lease) == .retire)
            guard action == .deliver_desk_outputs else {
                #expect(to.queues.flatMap(\.pending).contains { $0.address == reply.address && $0.baseName == reply.baseName })
                return
            }
            // Interned targets can number their tickets differently. Follow the
            // actual delivery to check the source ticket and compare its full state.
            var delivery = OwnedCallerHall.Interleaving(snapshot: from)
            try delivery.step(action)
            #expect(delivery.snapshot == to)
            #expect(delivery.snapshot.leases.disposition(lease) == .invalid)
            #expect(delivery.snapshot.members == from.members)
            retired += 1
            if before.contains(where: { $0.number == reply.address?.copy }) { reopened += 1 }
            #expect(to.members == from.members)
        }
        #expect(requests == 22 && answers == 10)
        #expect(retired == 48 && reopened == 28)
    }
}
