import SwiftTLA
@testable import CheckFixtures
import Foundation
import GateRecordFixtures
import SwiftTLATesting
import Testing

/// The Infinite Deli of the docs and the README, one report for each step of the walk. Each expectation is
/// worked out by hand from the model. The last test checks that every report the docs quote is what the checker prints.
@Suite("The deli, step by step", .serialized)
struct DeliTests {
    /// The steps of the walk, each run once and kept, in the order the chapter tells them.
    private actor Reports {
        static let shared = Reports()
        private var done: [String: SwiftTLATesting.CheckReport] = [:]

        func report(_ step: String, _ run: () async throws -> SwiftTLATesting.CheckReport) async throws -> SwiftTLATesting.CheckReport {
            if let report = done[step] { return report }
            var report: SwiftTLATesting.CheckReport?
            await withKnownIssue(isIntermittent: true) { report = try await run() }
            let found = try #require(report)
            done[step] = found
            print("=== \(step)\n\(found.description)\n=== end")
            return found
        }
    }

    private static func steps() async throws -> [SwiftTLATesting.CheckReport] {
        let reports = Reports.shared
        return [
            try await reports.report("invariant") { try await #check(Deli.self, claims: \.servesInOrder) },
            try await reports.report("reachable") {
                try await #check(Deli.self, claims: \.servesInOrder, \.everyoneCanGetASandwich)
            },
            try await reports.report("deli") { try await #check(Deli.self) },
            try await reports.report("fair") { try await #check(CounterDeli.self) },
            try await reports.report("endless") { try await #check(EndlessDeli.self) },
            try await reports.report("soldOut") { try await #check(SoldOutDeli.self) },
            try await reports.report("closing") { try await #check(ClosingDeli.self) },
            try await reports.report("walkIn") { try await #check(WalkInDeli.self) },
            try await reports.report("walkOut") { try await #check(WalkOutDeli.self) },
        ]
    }

    @Test("the deli runs as plain Swift: serving nobody is refused, a payment then a serve hands over a sandwich")
    func playWithTheDeli() throws {
        var deli = Deli()
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "waiting > 0 does not hold")) {
            try deli.send(.serve)
        }
        #expect(deli.nowServing == 0 && deli.nextTicket == 0)
        #expect(try deli.send(.pay) == [])
        #expect(try deli.send(.serve) == [.sandwich(ticket: 0)])
        #expect(deli.nowServing == 1)
        #expect(deli.nextTicket == 1)
    }

    @Test("with its own counter, a payment is all it takes: the sandwich comes back")
    func payAndGetServed() throws {
        var deli = CounterDeli()
        #expect(try deli.send(.pay) == [.sandwich(ticket: 0)])
        #expect(try deli.send(.pay) == [.sandwich(ticket: 1)])
        #expect(deli.nowServing == 2)
    }

    @Test("five customers: served in order, and everyone can get a sandwich")
    func fiveCustomers() async throws {
        let steps = try await Self.steps()
        #expect(steps[0].outcome == .held)
        #expect(steps[1].outcome == .held)
        // nextTicket from 0 to 5 and nowServing from 0 to nextTicket: 1 + 2 + ... + 6 = 21. The sandwich just handed
        // over is part of the state too: 10 of those pairs can be reached both by a payment and by a sandwich.
        #expect(steps[1].distinctStates == 31)
    }

    @Test("with nothing to make the counter call anyone, a customer pays and the deli sits there")
    func ignored() async throws {
        let report = try await Self.steps()[2]
        #expect(report.outcome == .violated("lineEmpties"))
        let last = try #require(report.trace?.steps.last?.state)
        #expect(last["nextTicket"] != last["nowServing"])
        // `serve` stays possible while the customer waits and is never taken: the report says to mark it fair.
        #expect(report.trace?.alwaysPossible.contains("serve") == true)
        #expect(report.description.contains("`serve` stays possible here and is never taken. If it is sure to happen, mark it `@Fair`."))
    }

    @Test("when the counter never ignores a waiting customer, nobody waits forever")
    func fair() async throws {
        let report = try await Self.steps()[3]
        #expect(report.outcome == .held)
        // The deli's 31: the counter's last sandwich stays part of the state once it has finished. TLC agrees.
        #expect(report.distinctStates == 31)
    }

    @Test("when new customers keep coming, the tickets climb forever and the check cannot finish")
    func endless() async throws {
        let report = try await Self.steps()[4]
        #expect(report.outcome == .stateLimitReached)
        #expect(report.distinctStates == 1_000_000)
    }

    @Test("150 sandwiches: the 151st customer pays for nothing")
    func soldOut() async throws {
        let report = try await Self.steps()[5]
        #expect(report.outcome == .violated("everyoneWhoPaysGetsASandwich"))
        let last = try #require(report.trace?.steps.last?.state)
        #expect(last["nextTicket"] == "151")
        #expect(last["sandwiches"] == "150")
    }

    @Test("closing time: declining the payment keeps every promise, and the staff go home")
    func closingTime() async throws {
        let report = try await Self.steps()[6]
        #expect(report.outcome == .held)
        // waiting from 0 to sandwiches, for each of the 151 stock levels: 151 * 152 / 2 = 11,476. And whether a
        // sandwich was just handed over (every pair but the 301 with nothing served or nobody waiting: 11,175 more).
        // That is 22,651, and TLC agrees.
        #expect(report.distinctStates == 22_651)
    }

    @Test("whoever walks in eats, and whoever stays home owes nothing; walking out hungry breaks the promise")
    func walkIns() async throws {
        let steps = try await Self.steps()
        #expect(steps[7].outcome == .held)
        #expect(steps[7].distinctStates == 27)
        let report = steps[8]
        #expect(report.outcome == .violated("everyoneWhoWalksInEats"))
        #expect(report.distinctStates == 27)
        let id = try #require(report.violatedId)
        let trace = try #require(report.trace)
        #expect(trace.steps.contains { $0.state["inside"]?.contains(id) == true })
        #expect(trace.steps.allSatisfy { $0.state["fed"]?.contains(id) == false })
    }

    @Test("every report the docs quote is what the checker prints")
    func docsQuoteTheChecker() async throws {
        let printed = try await Self.steps().map {
            Set($0.description.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) })
        }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for file in ["README.md", "Documentation/WhatsTrueOverTime.md"] {
            let text = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
            // Each ```text block that quotes a deli report: every line of it is a line of one printed report. A line
            // of three dots stands for steps left out of a long trace.
            let blocks = text.components(separatedBy: "```text\n").dropFirst().map { $0.components(separatedBy: "```")[0] }
            for block in blocks where block.contains("Deli") || block.contains("Claims:") {
                let lines = block.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty && $0 != "..." }
                #expect(printed.contains { report in lines.allSatisfy(report.contains) }, "\(file):\n\(block)")
            }
        }
    }
}
