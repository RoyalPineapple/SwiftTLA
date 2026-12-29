import Foundation
@testable import SwiftTLA
import Testing

struct AuthorModelShape: Sendable, CustomTestStringConvertible {
    let name: String
    let verify: @Sendable () throws -> Void
    var testDescription: String { name }

    init<Spec: SystemSpecification>(_ name: String, _: Spec.Type, copies: [String: Int] = [:])
    where Spec.Configuration == EmptyModelConfiguration {
        self.name = name
        verify = { try Self.verifyClaims(Spec.self, name: name, copies: copies) }
    }

    private static func verifyClaims<Spec: SystemSpecification>(_: Spec.Type, name: String, copies: [String: Int]) throws
    where Spec.Configuration == EmptyModelConfiguration {
        typealias System = SystemMachine<Spec>
        let selected = Set(System.Property.allCases)
        // Match #check. The action-only fixtures deliberately run out of inputs after delivery.
        let stopping: ValidationExpectation? = System._checksStopping ? .satisfied : nil
        let report = try CheckRequest<System>(name, checking: selected, deadlock: stopping,
            starts: { _ in try System.initialMachines(copies: copies) }).checkReport(maximumStates: 100_000)
        try verifyCompletion(report, name: name)
    }

    static func verifyCompletion<Spec: SystemSpecification>(_ report: CheckReport<SystemMachine<Spec>>, name: String) throws {
        typealias System = SystemMachine<Spec>
        let selected = Set(System.Property.allCases)
        let stopping: ValidationExpectation? = System._checksStopping ? .satisfied : nil
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("\(name): \(report)")
            return
        }
        let names = System.claimSwiftNames
        let own = Spec.claims.compactMap { names[$0.property] }
        #expect(own.starts(with: ["done", "settles"]))
        let authored = Set(names.values)
        #expect(authored.count == names.count)
        if Spec.members.contains(where: { $0.role == "p" }) {
            #expect(authored.contains("p.done") && authored.contains("p.settles"))
        }
        #expect(report.deadlockResult?.observed == stopping)
        #expect(graph.safetyViolations.isEmpty)
        #expect(Set(report.propertyResults.keys) == selected)
        #expect(report.propertyResults.values.allSatisfy { $0.observed == .satisfied })
        let settles = try #require(names.first { $0.value == "settles" }?.key)
        #expect(graph.temporalResults[settles]?.status == .satisfied)
        for (claim, result) in graph.temporalResults {
            #expect(result.status == .satisfied, "\(name).\(names[claim] ?? "?")")
        }
        #expect(System.reachabilityProperties.contains { names[$0] == "done" })
        for goal in System.reachabilityProperties {
            guard case .reached(let path, _)? = report.goals[goal] else {
                Issue.record("\(name).\(names[goal] ?? "?") was never reached")
                continue
            }
            #expect(!path.isEmpty && path.first?.action == nil)
            #expect(path.dropFirst().allSatisfy { $0.action != nil })
        }
    }
}

@Suite("The Checker judges authored claims on the retained graph")
struct AuthorModelCheckTests {
    /// The linked members include processes that await a reply and actions that both send and emit.
    /// The catalog supplies the generated machine graph for each of these shapes.
    static let shapes: [AuthorModelShape] = [
        .init("T_L1_NLN", T_L1_NLN._SwiftTLASystem.self),
        .init("T_L1_NNN", T_L1_NNN._SwiftTLASystem.self),
        .init("T_L1_PNN", T_L1_PNN._SwiftTLASystem.self),
        .init("WL_L1_NLN", WL_L1_NLN._SwiftTLASystem.self),
        .init("WL_L1_NNN", WL_L1_NNN._SwiftTLASystem.self),
        .init("WL_L1_PNN", WL_L1_PNN._SwiftTLASystem.self),
        .init("T_L1_NLS", T_L1_NLS._SwiftTLASystem.self),
        .init("T_L1_NNS", T_L1_NNS._SwiftTLASystem.self),
        .init("T_L1_NON", T_L1_NON._SwiftTLASystem.self),
        .init("T_L1_PLN", T_L1_PLN._SwiftTLASystem.self),
        .init("T_L1_PLS", T_L1_PLS._SwiftTLASystem.self),
        .init("T_L1_PNS", T_L1_PNS._SwiftTLASystem.self),
        .init("T_L1_PON", T_L1_PON._SwiftTLASystem.self),
        .init("WL_L1_NLS", WL_L1_NLS._SwiftTLASystem.self),
        .init("WL_L1_NNS", WL_L1_NNS._SwiftTLASystem.self),
        .init("WL_L1_NON", WL_L1_NON._SwiftTLASystem.self),
        .init("WL_L1_PLN", WL_L1_PLN._SwiftTLASystem.self),
        .init("WL_L1_PLS", WL_L1_PLS._SwiftTLASystem.self),
        .init("WL_L1_PNS", WL_L1_PNS._SwiftTLASystem.self),
        .init("WL_L1_PON", WL_L1_PON._SwiftTLASystem.self),
        .init("T_O1_NNN", T_O1_NNN._SwiftTLASystem.self),
        .init("T_O1_NON", T_O1_NON._SwiftTLASystem.self),
        .init("T_O1_PNN", T_O1_PNN._SwiftTLASystem.self),
        .init("WO_O1_NNN", WO_O1_NNN._SwiftTLASystem.self),
        .init("WO_O1_NON", WO_O1_NON._SwiftTLASystem.self),
        .init("WO_O1_PNN", WO_O1_PNN._SwiftTLASystem.self),
        // Holders of a dictionary of copies of a model without members, and a model owning such a holder.
        .init("T_OC_NNN", T_OC_NNN._SwiftTLASystem.self, copies: ["ms": 2]),
        .init("T_OC_PNN", T_OC_PNN._SwiftTLASystem.self, copies: ["ms": 2]),
        .init("WO_OC_NNN", WO_OC_NNN._SwiftTLASystem.self, copies: ["p.ms": 2]),
        .init("WO_OC_PNN", WO_OC_PNN._SwiftTLASystem.self, copies: ["p.ms": 2]),
        .init("T_L1_NOS", T_L1_NOS._SwiftTLASystem.self),
        .init("T_L1_PLA", T_L1_PLA._SwiftTLASystem.self),
        .init("T_L1_PNA", T_L1_PNA._SwiftTLASystem.self),
        .init("T_L1_POA", T_L1_POA._SwiftTLASystem.self),
        .init("T_L1_POS", T_L1_POS._SwiftTLASystem.self),
        .init("WL_L1_NOS", WL_L1_NOS._SwiftTLASystem.self),
        .init("WL_L1_PLA", WL_L1_PLA._SwiftTLASystem.self),
        .init("WL_L1_PNA", WL_L1_PNA._SwiftTLASystem.self),
        .init("WL_L1_POA", WL_L1_POA._SwiftTLASystem.self),
        .init("WL_L1_POS", WL_L1_POS._SwiftTLASystem.self),
    ]

    @Test("The selected temporal claims hold under fairness and every @Reachable has a witness", arguments: shapes)
    func claims(_ shape: AuthorModelShape) throws {
        try shape.verify()
    }

    static let twins: [BrokenTwin] = [
        .init("T_L1_NLN_Broken", T_L1_NLN_Broken._SwiftTLASystem.self,
              fails: { $0.heard }),
        .init("T_L1_NNN_Broken", T_L1_NNN_Broken._SwiftTLASystem.self,
              fails: { $0.heard }),
        .init("T_L1_PNN_Broken", T_L1_PNN_Broken._SwiftTLASystem.self,
              fails: { $0.heard }),
        .init("WL_L1_NLN_Broken", WL_L1_NLN_Broken._SwiftTLASystem.self,
              fails: { $0.heard }),
        .init("WL_L1_NNN_Broken", WL_L1_NNN_Broken._SwiftTLASystem.self,
              fails: { $0.heard }),
        .init("WL_L1_PNN_Broken", WL_L1_PNN_Broken._SwiftTLASystem.self,
              fails: { $0.heard }),
        .init("T_O1_NNN_Broken", T_O1_NNN_Broken._SwiftTLASystem.self,
              fails: { $0.heard }),
        .init("T_O1_NON_Broken", T_O1_NON_Broken._SwiftTLASystem.self,
              fails: { $0.heard }),
        .init("T_O1_PNN_Broken", T_O1_PNN_Broken._SwiftTLASystem.self,
              fails: { $0.heard }),
        .init("WO_O1_NNN_Broken", WO_O1_NNN_Broken._SwiftTLASystem.self,
              fails: { $0.heard }),
        .init("WO_O1_NON_Broken", WO_O1_NON_Broken._SwiftTLASystem.self,
              fails: { $0.heard }),
        .init("WO_O1_PNN_Broken", WO_O1_PNN_Broken._SwiftTLASystem.self,
              fails: { $0.heard }),
        // A member's own claim, judged through its holder's value and named by where the member sits.
        .init("T_O1_MemberClaim_Broken", T_O1_MemberClaim_Broken._SwiftTLASystem.self,
              claim: "m.neverRung", fails: { $0.m.rung }),
    ]

    @Test("The authored first failure agrees with the typed invariant witness", arguments: twins)
    func brokenTwin(_ twin: BrokenTwin) throws {
        try twin.verify()
    }

    /// Owned shapes whose member's process is `@Unfair` (UnfairMemberFixtures): a single member, a member two levels
    /// down and a dictionary of copies.
    static let unfairTwins: [UnfairTwin] = [
        .init("T_O1_PNN", T_O1_PNN_Unfair._SwiftTLASystem.self),
        .init("WO_O1_PNN", WO_O1_PNN_Unfair._SwiftTLASystem.self),
        .init("T_OC_PNN", T_OC_PNN_Unfair._SwiftTLASystem.self, copies: ["ms": 2]),
    ]

    @Test("An unfair member violates settles on the retained export graph", arguments: unfairTwins)
    func unfairMember(_ twin: UnfairTwin) throws {
        try twin.verify()
    }
}

/// Check the concrete prefix against the independently supplied predicate and each incoming action.
struct BrokenTwin: Sendable, CustomTestStringConvertible {
    let name: String
    let verify: @Sendable () throws -> Void
    var testDescription: String { name }

    init<Spec: SystemSpecification>(
        _ name: String, _: Spec.Type, claim: String = "neverHeard", fails: @escaping @Sendable (Spec.Model) -> Bool
    ) where Spec.Configuration == EmptyModelConfiguration {
        self.name = name
        verify = {
            typealias System = SystemMachine<Spec>
            let starts = try System.initialMachines(copies: [:])
            let report = try CheckRequest<System>(name, checking: Set(System.Property.allCases), deadlock: nil,
                starts: { _ in starts })
                .checkReport(maximumStates: 100_000)
            guard case .counterexample(let counterexample) = report.outcome else {
                Issue.record("Expected an invariant failure for \(name).\(claim)")
                return
            }
            let property = try #require(System.claimSwiftNames.first { $0.value == claim }?.key)
            #expect(counterexample.violations == [.invariant(property)])
            let path = counterexample.trace
            try #require(path.count > 1)
            #expect(path.first?.action == nil)
            #expect(starts.map(\.snapshot).contains(path[0].state))
            for (source, target) in zip(path, path.dropFirst()) {
                let current = System(snapshot: source.state)
                #expect(try !fails(current._systemModel()))
                let action = try #require(target.action)
                let next = try #require(try current.successor(for: action, matching: target.state))
                #expect(next.snapshot == target.state)
            }
            let last = try #require(path.last)
            #expect(try fails(System(snapshot: last.state)._systemModel()))
        }
    }
}

struct UnfairTwin: Sendable, CustomTestStringConvertible {
    let name: String
    let verify: @Sendable () throws -> Void
    var testDescription: String { name }

    init<Spec: SystemSpecification>(_ fair: String, _: Spec.Type, copies: [String: Int] = [:])
    where Spec.Configuration == EmptyModelConfiguration {
        let name = fair + "_Unfair"
        self.name = name
        verify = {
            typealias System = SystemMachine<Spec>
            let report = try CheckRequest<System>(name, checking: Set(System.Property.allCases), deadlock: nil,
                starts: { _ in try System.initialMachines(copies: copies) })
                .checkReport(maximumStates: 100_000)
            let settles = try #require(System.claimSwiftNames.first { $0.value == "settles" }?.key)
            #expect(report.propertyResults[settles]?.observed == .violated)
            guard case .exhausted(let graph) = report.outcome else {
                Issue.record("Missing liveness evidence for \(name)")
                return
            }
            #expect(graph.safetyViolations.isEmpty)
            // Removing fairness must preserve the physical graph, down to each member id.
            let held = try #require(try ShapeFiles.golden(fair))
            let expected = try ShapeGraph(held: Set(held.map { line in
                line.replacingOccurrences(of: "M_PNN1", with: "M_PNN_Unfair1")
                    .replacingOccurrences(of: "M_PNN2", with: "M_PNN_Unfair2")
            }))
            let actual = try ShapeGraph(checking: graph)
            #expect(actual.isIsomorphic(to: expected))
            let result = try #require(graph.temporalResults[settles])
            #expect(result.status == .violated)
            let behavior = try #require(result.witness)
            #expect(!behavior.cycleActions.isEmpty && behavior.cycle.count == behavior.cycleActions.count + 1)
            #expect(behavior.cycle.first == behavior.cycle.last)
        }
    }
}
