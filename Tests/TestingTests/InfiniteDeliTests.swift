import Foundation
import GateRecordFixtures
import SwiftTLATesting
import Testing

/// The deli of the README and the guide's "What's true over time". Each expectation is worked out by hand from the
/// model; the state counts agree with a separate breadth-first walk of each model. The last test checks that every
/// report the docs quote is what the checker prints.
@Suite("The Infinite Deli")
struct InfiniteDeliTests {
    private static func violates(_ name: String, check: () async throws -> CheckReport) async throws -> CheckReport {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await check()
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("violated \(name)") }
        }
        let found = try #require(report)
        #expect(found.outcome == .violated(name))
        return found
    }

    private static func closingTime() async throws -> CheckReport { try await #check(Deli.self) }
    private static func skippedOrder() async throws -> CheckReport {
        try await #check(SkippingDeli.self, claims: \.servesCustomersInOrder)
    }
    private static func skipped() async throws -> CheckReport {
        try await violates("everyoneEats") { try await #check(SkippingDeli.self, claims: \.everyoneEats) }
    }
    private static func shouting() async throws -> CheckReport {
        try await violates("everyoneEats") { try await #check(ShoutingInfiniteDeli.self, claims: \.everyoneEats) }
    }
    private static func lineEats() async throws -> CheckReport { try await #check(InfiniteDeli.self, claims: \.everyoneEats) }
    private static func neverABreak() async throws -> CheckReport {
        try await violates("staffGetABreak") { try await #check(InfiniteDeli.self, claims: \.staffGetABreak) }
    }

    private static func walkIn() async throws -> CheckReport { try await #check(WalkInDeli.self) }
    private static func walkOut() async throws -> CheckReport {
        try await violates("everyoneWhoWalksInEats") { try await #check(WalkOutDeli.self) }
    }

    @Test("at closing time everyone eats, in order, and the staff get a break")
    func closingTimeHolds() async throws {
        let report = try await Self.closingTime()
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 38)
    }

    @Test("a counter that skips a number keeps the order and leaves the customer holding 8 hungry")
    func skippedNumber() async throws {
        #expect(try await Self.skippedOrder().outcome == .held)
        let report = try await Self.skipped()
        #expect(report.distinctStates == 34)
        // The failing id is whoever holds 8 when the counter has moved past it.
        let id = try #require(report.violatedId)
        let last = try #require(report.trace?.steps.last?.state["tickets"])
        #expect(last.contains("\(id): 8"), "\(last)")
    }

    @Test("in the deli that never closes, serving whoever shouts starves someone")
    func shoutingStarves() async throws {
        let report = try await Self.shouting()
        // The failing id stands in line in every state of the cycle.
        let id = try #require(report.violatedId)
        let trace = try #require(report.trace)
        let start = try #require(trace.cycleStart)
        for step in trace.steps[start...] {
            #expect(step.state["line"]?.contains(id) == true, "\(step.state)")
        }
    }

    @Test("in the deli that never closes, the line feeds everyone, and the line never empties")
    func lineFeedsEveryone() async throws {
        #expect(try await Self.lineEats().outcome == .held)
        let report = try await Self.neverABreak()
        #expect(report.violatedId == nil)
        let trace = try #require(report.trace)
        let start = try #require(trace.cycleStart)
        for step in trace.steps[start...] { #expect(step.state["line"] != "[]") }
    }

    @Test("whoever walks in eats, and whoever stays home owes nothing; walking out hungry breaks the promise")
    func walkIns() async throws {
        let held = try await Self.walkIn()
        #expect(held.outcome == .held)
        #expect(held.distinctStates == 27)
        let report = try await Self.walkOut()
        #expect(report.distinctStates == 27)
        // The failing id walked in, was never fed, and is not inside when the run settles.
        let id = try #require(report.violatedId)
        let trace = try #require(report.trace)
        #expect(trace.steps.contains { $0.state["inside"]?.contains(id) == true })
        #expect(trace.steps.allSatisfy { $0.state["fed"]?.contains(id) == false })
    }

    @Test("every report the docs quote is what the checker prints")
    func docsQuoteTheChecker() async throws {
        let printed = try await [Self.closingTime(), Self.skippedOrder(), Self.skipped(), Self.shouting(), Self.lineEats(),
            Self.neverABreak(), Self.walkIn(), Self.walkOut()].map { Set($0.description.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }) }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for file in ["README.md", "Documentation/WhatsTrueOverTime.md"] {
            let text = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
            // Each ```text block that quotes a deli report: every line of it is a line of one printed report.
            let blocks = text.components(separatedBy: "```text\n").dropFirst().map { $0.components(separatedBy: "```")[0] }
            for block in blocks where block.contains("Deli") || block.contains("Claims:") {
                let lines = block.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                #expect(printed.contains { report in lines.allSatisfy(report.contains) }, "\(file):\n\(block)")
            }
        }
    }
}
