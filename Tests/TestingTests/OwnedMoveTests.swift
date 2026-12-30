@testable import CheckFixtures
import SwiftTLA
import SwiftTLATesting
import Testing

struct OwnedMoveTests {
    @Test func aChangeOnlyInTheChildIsAMove() async throws {
        let start = try _CheckedSubject<MoveRoom>(configuredWith: .init())
        let edges = try start.successors()
        #expect(edges.count == 2)
        #expect(edges.filter { $0.machine.snapshot == start.snapshot }.count == 1)
        #expect(!_CheckedSubject<MoveRoom>.invariantProperties.contains(.consumesOne))
        #expect(_CheckedSubject<MoveRoom>.formalPropertyNames[.consumesOne] == "SingleItem")
        #expect(_CheckedSubject<MoveRoom>.claimSwiftNames[.consumesOne] == "consumesOne")
        let report = try await #check(MoveRoom.self, claims: \.consumesOne)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 2)
        let bound = try await #check(MoveRoom.self, claims: \.boundPair)
        #expect(bound.outcome == .held)
        #expect(bound.distinctStates == 2)

        var broken: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            broken = try await #check(MoveRoom.self, claims: \.consumesTwo)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("MoveRoom violated consumesTwo") }
        }
        #expect(broken?.outcome == .violated("consumesTwo"))
    }

    @Test func postingAloneChangesTheCompleteSnapshot() throws {
        let start = try _CheckedSubject<MixedMoveRoom>(configuredWith: .init())
        let edges = try start.successors()
        try #require(edges.count == 1)
        let target = edges[0].machine
        #expect(start.snapshot != target.snapshot)
        let selected = try start.temporalProperties(checking: [.consumed])
        guard case .always(let predicate) = try #require(selected[.consumed]) else {
            Issue.record("Expected a move predicate")
            return
        }
        #expect(try predicate(start.snapshot, start.snapshot))
        #expect(try !predicate(start.snapshot, target.snapshot))
    }

    @Test func casePayloadAndSelectionLocalKeepTheirOwnBindings() throws {
        let start = try _CheckedSubject<ShadowedReply>(configuredWith: .init())
        let edges = try start.successors()
        try #require(edges.count == 1)
        let before = start.snapshot
        let after = edges[0].machine.snapshot
        let claims = try start.temporalProperties(checking: [.oneAnswer, .neverEntersTwo])
        guard case .always(let answer) = try #require(claims[.oneAnswer]),
              case .always(let selected) = try #require(claims[.neverEntersTwo]) else {
            Issue.record("Expected both move predicates")
            return
        }
        // The payload has one item, while the source count is zero.
        #expect(try answer(before, after))
        #expect(try !answer(after, before))
        // The selected Bool changes from false to true. A read of the
        // successor field instead of the local would leave it false.
        #expect(try !selected(before, after))
        #expect(try selected(after, before))
    }

    @Test func storedFieldMoveReadsBothEndpointsWithoutProbingAnotherTurn() throws {
        let start = try _CheckedSubject<MoveReadiness>(configuredWith: .init())
        var value = try start._systemModelForStep()
        try value.deliver()
        let target = try start._systemStored(value)
        let selected = try start.temporalProperties(checking: [.consumesOne])
        guard case .always(let predicate) = try #require(selected[.consumesOne]) else {
            Issue.record("Expected a move predicate")
            return
        }
        #expect(try predicate(start.snapshot, start.snapshot))
        #expect(try predicate(start.snapshot, target.snapshot))
        #expect(try !predicate(target.snapshot, start.snapshot))
        #expect(throws: NativeMachineEvaluationError.self) { _ = try start._systemModel() }
        #expect(throws: NativeMachineEvaluationError.self) { _ = try target._systemModel() }
    }
}
