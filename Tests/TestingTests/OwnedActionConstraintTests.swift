@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import Testing

struct OwnedActionConstraintTests {
    @Test("An unchanged child can reject a sibling step at either depth and in either probe order",
          arguments: [false, true])
    func admission(peerFirst: Bool) throws {
        try probe(_CheckedSubject<AdmissionPair>.self, flip: .flipLatch, touch: .touchPeer, peerFirst: peerFirst) { $0 }
        try probe(_CheckedSubject<AdmissionCabinet>.self, flip: .flipLatch, touch: .touchPeer, peerFirst: peerFirst) { $0.pair }
    }

    private func probe<Spec: SystemSpecification>(
        _ type: SystemSnapshot<Spec>.Type, flip: Spec.Action, touch: Spec.Action, peerFirst: Bool,
        pair: (Spec.Model) -> AdmissionPair
    ) throws where Spec.Configuration == EmptyModelConfiguration {
        let start = try type.init(configuredWith: .init())
        #expect(type.hasActionConstraint)
        let before = try pair(start._liveState)
        #expect(!before.latch.raised && !before.peer.touched)
        for action in (peerFirst ? [touch, flip] : [flip, touch]) {
            #expect(try start.isEnabled(action))
            var next = start
            try next.step(action)
            let after = try pair(next._liveState)
            #expect(after.latch.raised == (action == flip))
            #expect(after.peer.touched == (action == touch))
            #expect(try permits(start, next) == (action == flip))
            if action == flip {
                #expect(try !permits(next, start))
            }
        }
    }

    // Exercise the protocol witness the checker uses, even if the concrete type has an overload.
    private func permits<M: StateMachine>(_ source: M, _ target: M) throws -> Bool {
        try source.satisfiesActionConstraint(to: target)
    }

    @Test("Only the rising edge is retained. The other three occurrences cost no state slots")
    func retainedRelation() throws {
        let start = try _CheckedSubject<AdmissionCabinet>(configuredWith: .init())
        let report = try start.checkReport(properties: [], checkDeadlock: false, maximumStates: 2)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Expected only the initial and raised states: \(report)")
            return
        }
        var raised = start
        try raised.step(.flipLatch)
        let rows = graph.transitions
        #expect(Set(rows.keys) == [start.snapshot, raised.snapshot])
        let edges = try #require(rows[start.snapshot])
        #expect(edges.map(\.action) == [.flipLatch])
        #expect(edges.map(\.target) == [raised.snapshot])
        #expect(rows[raised.snapshot]?.isEmpty == true)
        #expect(report.coverage.context.hasActionConstraint)
        #expect(report.coverage.context.actionConstraintNames == ["pair_latch_rises"])
        #expect(report.coverage.context.traversal?.exclusions.actionCandidates == 3)
    }

    @Test("The excluded sibling arrival can still witness the pair's lifted invariant")
    func excludedArrival() throws {
        typealias Machine = _CheckedSubject<AdmissionCabinet>
        var live = try Machine(configuredWith: .init())
        let matches = Machine.claimSwiftNames.filter { $0.value == "pair.untouched" }
        let untouched = try #require(matches.first?.key)
        let report = try live.checkReport(properties: [untouched], checkDeadlock: false, maximumStates: 2)
        guard case .counterexample(let witness) = report.outcome else {
            Issue.record("Expected a raw safety finding at the excluded target: \(report)")
            return
        }
        #expect(report.coverage.propertyResults[untouched]?.observed == .violated)
        #expect(report.coverage.counterexampleAdmission == .excludedByActionConstraint)
        #expect(witness.admission == .excludedByActionConstraint)
        #expect(witness.trace.last?.action == .touchPeer)
        let start = live.snapshot
        try live.step(.touchPeer)
        #expect(witness.trace.map(\.state) == [start, live.snapshot])
    }
}
