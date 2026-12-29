@testable import CheckFixtures
import Foundation
import SwiftTLA
@testable import SwiftTLATesting
import Testing

struct RecoveryPathTests {
    @Test("An interrupted breadcrumb cannot splice two phases, sources or searches")
    func interruptedPublication() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let site = CheckSite(directory: directory)
        defer { site.remove() }
        let file = directory.appendingPathComponent(CheckSite.file)
        let child = try #require(ChildSite<CyclingCounter>(site: site))
        _ = try #require(child.beginSearch(retaining: true))
        child.site("action east")
        child.source(1)
        let old = try Data(contentsOf: file)
        let snapshot = try #require(site.read())
        let second = try #require(child.beginSearch(retaining: true))
        child.site("action west")
        child.source(4)
        let new = try Data(contentsOf: file)
        #expect(site.read()?.storage == second)
        #expect(site.read()?.source == 4)

        // Publish the opening generation and an arbitrary prefix, leaving the old tail.
        // Also simulate a reordered write where the new markers surround one stale field.
        var interrupted = new
        interrupted.replaceSubrange((CheckSite.size - 8)..., with: old.suffix(8))
        try interrupted.write(to: file)
        #expect(site.read() == nil)
        for offset in [0, 8, 16, 24, 32, CheckSite.size - 16, CheckSite.size - 8] {
            var damaged = new
            damaged[offset] ^= 1
            try damaged.write(to: file)
            #expect(site.read() == nil, "Accepted changed byte at \(offset)")
        }
        try new.prefix(64).write(to: file)
        #expect(site.read() == nil)

        // The one parent snapshot stays bound to its old source even if the slot disappears.
        let log = TraceLog("")
        let crash = log.report(model: "Example", maximumStates: 10, signal: "SIGILL",
                               failure: RuntimeFailure(), location: snapshot)
        guard case .crashed(let retained) = crash.outcome else {
            Issue.record("Expected original signal")
            return
        }
        #expect(retained.during == "action east (source 2, incomplete path)")
        #expect(snapshot.storage == directory)
        let missing = log.report(model: "Example", maximumStates: 10, signal: "SIGILL",
                                 failure: RuntimeFailure(), location: site.read())
        guard case .crashed(let original) = missing.outcome else {
            Issue.record("Expected original signal")
            return
        }
        #expect(original.signal == "SIGILL")
        #expect(original.during == "unknown phase (incomplete evidence)")
        #expect(missing.trace == nil)
    }

    @Test("An oversized phase invalidates a previous complete receipt and can be superseded")
    func oversizedSite() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let site = CheckSite(directory: directory)
        defer { site.remove() }
        let child = try #require(ChildSite<CyclingCounter>(site: site))
        child.site("before")
        #expect(site.read()?.phase == "before")
        child.site(String(repeating: "é", count: CheckSite.size))
        #expect(site.read() == nil)
        child.site("after")
        #expect(site.read()?.phase == "after")
    }

    @Test("The current source binds to exactly one retained search, including delayed claim reads")
    func receiptOwnership() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let site = CheckSite(directory: directory)
        defer { site.remove() }
        typealias Counter = CyclingCounter
        let child = try #require(ChildSite<Counter>(site: site))
        func publish(_ folder: URL, occurrence: Int) throws -> SharedDiscovery.Frozen {
            guard var writer = SharedDiscovery(writing: folder, capacity: 2) else {
                throw ExplorationError.configurationMismatch
            }
            try writer.append(id: 0, source: nil, slot: 0, occurrence: occurrence, receipt: nil)
            try writer.append(id: 1, source: 0, slot: occurrence, occurrence: occurrence, receipt: nil)
            return try writer.finish()
        }

        let first = try publish(try #require(child.beginSearch(retaining: true)), occurrence: 3)
        child.source(1)
        #expect(site.read()?.storage == directory)
        let secondFolder = try #require(child.beginSearch(retaining: true))
        #expect(site.read()?.source == nil)
        #expect(secondFolder != directory)
        // The new mapping does not exist until the admission writer opens it.
        child.action(Counter.Action.advance, at: 1)
        let beforeOpening = try #require(site.read())
        #expect(beforeOpening.storage == secondFolder)
        if let _ = SharedDiscovery(reading: secondFolder) { Issue.record("Reused the first search") }
        let second = try publish(secondFolder, occurrence: 9)
        child.action(Counter.Action.advance, at: 1)
        let claim = try #require(Counter.invariantProperties.first)
        child.temporal(claim, at: nil)
        #expect(site.read()?.source == nil)
        child.source(1)
        let location = try #require(site.read())
        #expect(location.source == 1)
        #expect(location.phase.hasPrefix("temporal claim "))
        let selected = try #require(location.storage)
        guard let recovered = SharedDiscovery(reading: selected) else {
            Issue.record("The second search left no readable evidence")
            return
        }
        #expect(recovered.entry(1)?.slot == 9)
        #expect(first.entry(1)?.slot == 3)
        #expect(second.entry(1)?.slot == 9)

        // A failed setup and a later streaming search must preserve the phase only.
        let occupied = site.storage(3)
        try FileManager.default.createDirectory(at: occupied, withIntermediateDirectories: false)
        #expect(child.beginSearch(retaining: true) == nil)
        child.source(1)
        #expect(site.read()?.storage == nil)
        #expect(child.beginSearch(retaining: false) == nil)
        child.source(1)
        #expect(site.read()?.storage == nil)
    }

    @Test("A crash recovers the second start and the admitted nested choice, ending before the overflow")
    func selectedStartAndChoice() async throws {
        let starts = try RecoveryPath.initialMachines()
        try #require(starts.map { $0.origin } == [7, 13, 19])

        var report: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            report = try await #check(RecoveryPath.self, maximumStates: 10)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("RecoveryPath crashed in action overflow") }
        }
        guard case .crashed(let crash) = report?.outcome else {
            Issue.record("Expected an overflow, got \(String(describing: report?.outcome))")
            return
        }
        #expect(crash.during == "action overflow")
        let path = try #require(report?.trace)
        let second = String(starts[1].origin)
        #expect(path.steps.map { $0.state["origin"] } == [second, second, second])
        try #require(path.steps.map(\.action) == [nil, "choose", "prepare"])
        let choice = try #require(path.steps[1].choice)
        #expect(choice.taken == [2, 1])
        #expect(choice.values == [.int(2), .int(1)])
        #expect(path.steps.map { $0.state["count"] } == [Int.max - 3, Int.max - 1, Int.max].map(String.init))
        #expect(path.cycleStart == nil)
    }

    @Test("The selected step may query a sibling's enabledness without spending the receipt twice")
    func enablednessDuringRecovery() async throws {
        var report: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            report = try await #check(EnabledPrefix.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("EnabledPrefix crashed in action overflow") }
        }
        guard case .crashed(let crash) = report?.outcome else {
            Issue.record("Expected an overflow")
            return
        }
        #expect(crash.during == "action overflow")
        let path = try #require(report?.trace)
        #expect(path.steps.map(\.action) == [nil, "advance"])
        #expect(path.steps.map { $0.state["value"] } == ["0", "1"])
    }
}
