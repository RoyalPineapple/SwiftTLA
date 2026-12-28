@_spi(Checking) import SwiftTLA
import SwiftTLATesting
import Testing
@testable import CheckFixtures

struct OrderedObligationsTests {
    private func verify(_ report: SwiftTLATesting.CheckReport, _ name: String, sink: Int?) throws {
        #expect(report.distinctStates == 3)
        #expect(report.transitions == 2)
        guard let sink else {
            #expect(report.outcome == .held)
            #expect(report.claims == [name: .held])
            #expect(report.trace == nil)
            return
        }
        #expect(report.outcome == .violated(name))
        #expect(report.claims == [name: .violated])
        let trace = try #require(report.trace)
        #expect(trace.cycleStart == 1)
        #expect(trace.steps.map { $0.state["node"] } == ["0", String(sink), String(sink)])
        #expect(trace.steps.map(\.action) == [nil, sink == 1 ? "left" : "right", nil])
    }

    private func checkIndex(_ leftOK: Bool, _ rightOK: Bool, forward: Int?, reverse: Int?) throws {
        // Public #check only reports an id for indexed declarations. Inspect the same authored
        // machine's native analysis for the zero-based ordered-conjunction positions.
        let machine = try OrderedObligations.Machine.makeMachine(configuration: .init(leftOK: leftOK, rightOK: rightOK))
        let report = try machine.checkReport(properties: [.forward, .reverse], checkDeadlock: false, maximumStates: 4)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Incomplete traversal: \(report)")
            return
        }
        for (claim, expected) in [(OrderedObligations.Machine.Property.forward, forward), (.reverse, reverse)] {
            let analysis = try #require(graph.temporalResults[claim])
            #expect(analysis.status == (expected == nil ? .satisfied : .violated))
            #expect(analysis.conjunct == expected)
        }
    }

    private func checkEndpoints(_ endpoints: SwiftTLATesting.CheckReport) {
        #expect(endpoints.outcome == .held)
        #expect(endpoints.claims == ["reachedLeft": .reached, "reachedRight": .reached])
        #expect(endpoints.witnesses["reachedLeft"]?.steps.map { $0.state["node"] } == ["0", "1"])
        #expect(endpoints.witnesses["reachedRight"]?.steps.map { $0.state["node"] } == ["0", "2"])
    }

    @Test func bothClausesHold() async throws {
        let endpoints = try await #check(OrderedObligations.self, configuration: .init(leftOK: true, rightOK: true),
            claims: \.reachedLeft, \.reachedRight)
        checkEndpoints(endpoints)
        let arrive = try await #check(OrderedObligations.self, configuration: .init(leftOK: true, rightOK: true),
            claims: \.arrive)
        try verify(arrive, "arrive", sink: nil)
        let stabilize = try await #check(OrderedObligations.self, configuration: .init(leftOK: true, rightOK: true),
            claims: \.stabilize)
        try verify(stabilize, "stabilize", sink: nil)
        let forward = try await #check(OrderedObligations.self, configuration: .init(leftOK: true, rightOK: true),
            claims: \.forward)
        try verify(forward, "forward", sink: nil)
        let reverse = try await #check(OrderedObligations.self, configuration: .init(leftOK: true, rightOK: true),
            claims: \.reverse)
        try verify(reverse, "reverse", sink: nil)
        try checkIndex(true, true, forward: nil, reverse: nil)
    }

    @Test func onlyArrivalFails() async throws {
        let endpoints = try await #check(OrderedObligations.self, configuration: .init(leftOK: false, rightOK: true),
            claims: \.reachedLeft, \.reachedRight)
        checkEndpoints(endpoints)
        let arrive = try await #check(OrderedObligations.self, configuration: .init(leftOK: false, rightOK: true),
            claims: \.arrive, failing: \.arrive)
        try verify(arrive, "arrive", sink: 1)
        let stabilize = try await #check(OrderedObligations.self, configuration: .init(leftOK: false, rightOK: true),
            claims: \.stabilize)
        try verify(stabilize, "stabilize", sink: nil)
        let forward = try await #check(OrderedObligations.self, configuration: .init(leftOK: false, rightOK: true),
            claims: \.forward, failing: \.forward)
        try verify(forward, "forward", sink: 1)
        let reverse = try await #check(OrderedObligations.self, configuration: .init(leftOK: false, rightOK: true),
            claims: \.reverse, failing: \.reverse)
        try verify(reverse, "reverse", sink: 1)
        try checkIndex(false, true, forward: 0, reverse: 1)
    }

    @Test func onlyStabilizationFails() async throws {
        let endpoints = try await #check(OrderedObligations.self, configuration: .init(leftOK: true, rightOK: false),
            claims: \.reachedLeft, \.reachedRight)
        checkEndpoints(endpoints)
        let arrive = try await #check(OrderedObligations.self, configuration: .init(leftOK: true, rightOK: false),
            claims: \.arrive)
        try verify(arrive, "arrive", sink: nil)
        let stabilize = try await #check(OrderedObligations.self, configuration: .init(leftOK: true, rightOK: false),
            claims: \.stabilize, failing: \.stabilize)
        try verify(stabilize, "stabilize", sink: 2)
        let forward = try await #check(OrderedObligations.self, configuration: .init(leftOK: true, rightOK: false),
            claims: \.forward, failing: \.forward)
        try verify(forward, "forward", sink: 2)
        let reverse = try await #check(OrderedObligations.self, configuration: .init(leftOK: true, rightOK: false),
            claims: \.reverse, failing: \.reverse)
        try verify(reverse, "reverse", sink: 2)
        try checkIndex(true, false, forward: 1, reverse: 0)
    }

    @Test func theFirstFailureFollowsTheAuthoredOrder() async throws {
        let endpoints = try await #check(OrderedObligations.self, configuration: .init(leftOK: false, rightOK: false),
            claims: \.reachedLeft, \.reachedRight)
        checkEndpoints(endpoints)
        let arrive = try await #check(OrderedObligations.self, configuration: .init(leftOK: false, rightOK: false),
            claims: \.arrive, failing: \.arrive)
        try verify(arrive, "arrive", sink: 1)
        let stabilize = try await #check(OrderedObligations.self, configuration: .init(leftOK: false, rightOK: false),
            claims: \.stabilize, failing: \.stabilize)
        try verify(stabilize, "stabilize", sink: 2)
        let forward = try await #check(OrderedObligations.self, configuration: .init(leftOK: false, rightOK: false),
            claims: \.forward, failing: \.forward)
        try verify(forward, "forward", sink: 1)
        let reverse = try await #check(OrderedObligations.self, configuration: .init(leftOK: false, rightOK: false),
            claims: \.reverse, failing: \.reverse)
        try verify(reverse, "reverse", sink: 2)
        try checkIndex(false, false, forward: 0, reverse: 0)
    }

    @Test func conditionalEventuality() async throws {
        let absent = try await #check(OrderedObligations.self, configuration: .init(leftOK: true, rightOK: true),
            claims: \.noTrigger)
        try verify(absent, "noTrigger", sink: nil)
        let missing = try await #check(OrderedObligations.self, configuration: .init(leftOK: true, rightOK: true),
            claims: \.noTarget, failing: \.noTarget)
        try verify(missing, "noTarget", sink: 1)

        let earlier = try await #check(TargetBeforeTrigger.self, claims: \.ifEver)
        #expect(earlier.outcome == .held)
        #expect(earlier.claims == ["ifEver": .held])
        let response = try await #check(TargetBeforeTrigger.self, claims: \.responds, failing: \.responds)
        #expect(response.outcome == .violated("responds"))
        #expect(response.claims == ["responds": .violated])
        let trace = try #require(response.trace)
        #expect(trace.steps.map { $0.state["vertex"] } == ["1", "2", "3", "3"])
        #expect(trace.steps.map(\.action) == [nil, "edge1", "edge2", nil])
        #expect(trace.cycleStart == 2)
    }
}
