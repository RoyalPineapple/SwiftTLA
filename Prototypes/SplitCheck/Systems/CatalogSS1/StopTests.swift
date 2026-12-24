import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

// Catalog SS1. Fixed product must: not report NoStopping/NoStuck held by pieces; report the stop (full check).

@Test func ss1Full() async throws {
    let report = await observe("SS1 full", { try await #check(Client.self) })
    #expect(report?.outcome == .stopped)
}

@Test func ss1HolderSide() async throws {
    let report = await observe("SS1 holder", { try await #check(ClientWithWorkerStandIn.self) })
    #expect(report?.outcome == .held)
}

@Test func ss1MemberSide() async throws {
    let report = await observe("SS1 member", { try await #check(WorkerHarness.self) })
    #expect(report?.outcome == .held)
}

/// Every state of the member's side, by the kit's own search over `successors()`, to compare with TLC's sideB (36).
@Test func ss1MemberSideStates() throws {
    var seen: Set<WorkerHarness.Machine.Snapshot> = []
    var queue = try WorkerHarness.Machine.initialMachines()
    var lines: [String] = []
    for machine in queue { seen.insert(machine.snapshot) }
    var next = 0
    while next < queue.count {
        let machine = queue[next]
        let fields = try machine.fields
        lines.append(fields.keys.sorted().map { "\($0)=\(fields[$0]!)" }.joined(separator: " "))
        for (_, successor) in try machine.successors() where seen.insert(successor.snapshot).inserted {
            queue.append(successor)
        }
        next += 1
    }
    print("SUMMARY SS1 member states by successors(): \(lines.count)")
    for line in lines.sorted() { print("STATE \(line)") }
}
