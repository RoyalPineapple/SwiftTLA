@testable import CheckFixtures
import Foundation
@_spi(Checking) @testable import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct OwnerProjectionTests {
    private let fixture = "../CheckFixtures/OwnerProjectionFixtures.swift"

    @Test("An authored self prefix, a delivery spelling and a renamed claim keep their actual roles")
    func recursiveRoleNames() throws {
        try check(_CheckedSubject<ProjectionSearch>(configuredWith: .init()), property: .valid, claim: "SearchValid",
            steps: ["retry", "resume", "self_named", "deliver_self__send_counter"],
            trace: { try $0._systemModel().counter.trace })
        try check(_CheckedSubject<ProjectionJudge>(configuredWith: .init()), property: .loops(.valid), claim: "loops_SearchValid",
            steps: ["loops_retry", "loops_resume", "loops_self_named", "loops_deliver_self__send_counter"],
            trace: { try $0._systemModel().loops.counter.trace })
        try check(_CheckedSubject<ProjectionOffice>(configuredWith: .init()), property: .judge(.loops(.valid)), claim: "judge_loops_SearchValid",
            steps: ["judge_loops_retry", "judge_loops_resume", "judge_loops_self_named", "judge_loops_deliver_self__send_counter"],
            trace: { try $0._systemModel().judge.loops.counter.trace })
    }

    private func check<M: StateMachine>(
        _ start: M, property: M.Property, claim: String, steps: [String], trace: (M) throws -> Int
    ) throws {
        let turn = try CheckedTurn(machine: M.self, in: fixture)
        let names = turn.exported.identifiers.orderedActions.map(\.text)
        #expect(names.sorted() == steps.sorted())
        #expect(M.formalPropertyNames[property] == claim)
        #expect(M.formalPropertyNames.values.filter { $0 == claim }.count == 1)
        #expect(M.invariantProperties.contains(property))
        let matches = turn.checked.claims.filter { $0.name.tla == claim }
        try #require(matches.count == 1)
        let declaration = try #require(matches.first)
        #expect(declaration.role == .invariant)
        _ = try turn.definition(claim)
        #expect(!names.contains(claim))

        let positions = ["retry", "resume", "self_named", "deliver_self__send_counter"]
        var current = start
        #expect(try trace(current) == 0)
        #expect(try current.violatedInvariants(checking: [property], atLevel: 0).isEmpty)
        for (index, label) in steps.enumerated() {
            let enabled = try current.successors()
            try #require(enabled.count == 1)
            let next = try #require(enabled.first)
            #expect(try current.formalCall(for: next.action).name == label)
            let body = try turn.definition(label)
            #expect(body.contains("\"\(positions[index])\""))
            if index + 1 < positions.count {
                #expect(body.contains("\"\(positions[index + 1])\""))
            }
            current = next.machine
            #expect(try trace(current) == [1, 12, 123, 1234][index])
            let failures = try current.violatedInvariants(checking: [property], atLevel: index + 1)
            #expect(failures == (index == 0 ? [property] : []))
        }
        #expect(try current.successors().isEmpty)
    }

    @Test("Two awaits of the same receiver method enter different arguments and write to different continuations")
    func callSites() throws {
        typealias Machine = _CheckedSubject<ProjectionRoom>
        let turn = try CheckedTurn(machine: Machine.self, in: fixture)
        let names = turn.exported.identifiers.orderedActions.map(\.text)
        let caller = ["loops_retryOfServer", "loops_retryOfServer2", "loops_afterRetryOfServer2"]
        #expect(names.count == 5)
        #expect(names.filter { $0.hasPrefix("loops_") }.sorted() == caller.sorted())
        let first = try turn.definition("loops_retryOfServer")
        let second = try turn.definition("loops_retryOfServer2")
        // A linked request evaluates each argument once. Check the binding actually used by the message.
        for (body, marker, site) in [(first, 1, 0), (second, 2, 1)] {
            let argument = try #require(body.firstMatch(of: #/marker \|-> (\w+),/#))
            #expect(body.contains("LET \(argument.1) == \(marker) IN"))
            #expect(body.contains("site |-> \(site)"))
        }

        var current = try Machine(configuredWith: .init())
        // Each await sends one message and receives exactly one answer.
        // On the two delivery edges inspect the actual wire, including direction.
        let path: [String?] = [caller[0], nil, nil, caller[1], nil, nil, caller[2]]
        for (index, label) in path.enumerated() {
            let edges = try current.successors()
            try #require(edges.count == 1)
            let edge = try #require(edges.first)
            if let label {
                #expect(try current.formalCall(for: edge.action).name == label)
            } else {
                let queue = try #require(current.snapshot.queues.firstIndex { !$0.pending.isEmpty })
                #expect(edge.action == current.wires[queue].delivery)
            }
            current = edge.machine
            let client = try current._systemModel().loops
            #expect(client.first == (index >= 3 ? 1 : 0))
            #expect(client.second == (index == 6 ? 2 : 0))
        }
        #expect(try current.successors().isEmpty)
    }

    @Test("An exact outer action cannot reuse a child turn, and a claim cannot replace the turn")
    func explicitCollision() throws {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel struct InnerRole {
                private(set) var finished = false
                @Process private static func run() async throws { try await finish() }
                @Step private mutating func finish() { finished = true }
            }
            @TLAModel struct OuterRole {
                @Owned private(set) var middle = InnerRole()
                @TLAName("ParentTurn") @Action mutating func stop() { stopped = true }
                private(set) var stopped = false
                @TLAName("ParentClaim") @Invariant var safe: Bool { !stopped || middle.finished }
            }
            """
        let control = try CheckedTurn(source: source, declaration: "OuterRole")
        #expect(control.exported.identifiers.orderedActions.map(\.text).sorted() == ["ParentTurn", "middle_finish"])
        _ = try control.definition("ParentClaim")
        for spelling in ["ParentTurn", "ParentClaim"] {
            let changed = source.replacingOccurrences(of: spelling, with: "middle_finish")
            let result = Gate.check(source: changed, file: "Collision.swift")
            if !result.diagnostics.isEmpty {
                #expect(result.diagnostics.contains { $0.message.contains("middle_finish") })
                continue
            }
            let target = try #require(result.models.first { $0.name.swift == "OuterRole" })
            #expect(throws: ExportDefect.self) { try target.exported() }
        }
    }
}
