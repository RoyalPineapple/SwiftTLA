import Foundation
@testable import SwiftTLA
import Testing

extension LinkedCompositionGraph {
    func observed(in composition: LinkedComposition) -> ShapeGraph {
        ShapeGraph(states: states.map { ShapeGraph.observe(composed: composition.formal($0)) },
                   starts: Set(starts), edges: edges.map { ($0.from, $0.to) })
    }
}

struct AuthorModelShape: Sendable, CustomTestStringConvertible {
    let name: String
    let composition: @Sendable () -> LinkedComposition?
    let verify: @Sendable () throws -> Void
    var testDescription: String { name }

    init<Spec: SystemSpecification>(_ name: String, _: Spec.Type, inputs: [Spec.Model._Action],
                                    _ top: @escaping @Sendable () -> Spec.Model)
    where Spec.Model: _LinkedComposable, Spec.Model._Action: Sendable, Spec.Configuration == EmptyModelConfiguration {
        typealias Top = Spec.Model
        self.name = name
        verify = { try Self.verifyClaims(Spec.self, name: name, copies: [:]) }
        composition = { LinkedComposition(composing: top(), inputs: inputs.map(Top._linkedInput)) }
    }

    /// A shape holding copies, with `copies` ids in each dictionary's pool: its inputs are every input at the start,
    /// a copy's id ranging over the pool (`ComposedShape`).
    init<Spec: SystemSpecification>(_: Spec.Type, _ name: String, copies: [String: Int])
    where Spec.Model: _LinkedComposable, Spec.Model._Input == SystemMachine<Spec>.Action,
          Spec.Configuration == EmptyModelConfiguration {
        self.name = name
        verify = { try Self.verifyClaims(Spec.self, name: name, copies: copies) }
        composition = {
            guard let start = try? SystemMachine<Spec>.initialMachines(copies: copies).first else { return nil }
            return try? start.withIDPools {
                try LinkedComposition(offering: start._systemModel())
            }
        }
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

@Suite("The Checker judges authored claims and the composer retains the exported graph")
struct AuthorModelCheckTests {
    /// The linked members include processes that await a reply and actions that both send and emit.
    /// The catalog supplies the generated machine graph for each of these shapes.
    static let shapes: [AuthorModelShape] = [
        .init("T_L1_NLN", T_L1_NLN._SwiftTLASystem.self, inputs: [.ring]) { T_L1_NLN() },
        .init("T_L1_NNN", T_L1_NNN._SwiftTLASystem.self, inputs: [.ring]) { T_L1_NNN() },
        .init("T_L1_PNN", T_L1_PNN._SwiftTLASystem.self, inputs: [.ring]) { T_L1_PNN() },
        .init("WL_L1_NLN", WL_L1_NLN._SwiftTLASystem.self, inputs: [.ring]) { WL_L1_NLN() },
        .init("WL_L1_NNN", WL_L1_NNN._SwiftTLASystem.self, inputs: [.ring]) { WL_L1_NNN() },
        .init("WL_L1_PNN", WL_L1_PNN._SwiftTLASystem.self, inputs: [.ring]) { WL_L1_PNN() },
        .init("T_L1_NLS", T_L1_NLS._SwiftTLASystem.self, inputs: [.ring]) { T_L1_NLS() },
        .init("T_L1_NNS", T_L1_NNS._SwiftTLASystem.self, inputs: [.ring]) { T_L1_NNS() },
        .init("T_L1_NON", T_L1_NON._SwiftTLASystem.self, inputs: [.ring]) { T_L1_NON() },
        .init("T_L1_PLN", T_L1_PLN._SwiftTLASystem.self, inputs: [.ring]) { T_L1_PLN() },
        .init("T_L1_PLS", T_L1_PLS._SwiftTLASystem.self, inputs: [.ring]) { T_L1_PLS() },
        .init("T_L1_PNS", T_L1_PNS._SwiftTLASystem.self, inputs: [.ring]) { T_L1_PNS() },
        .init("T_L1_PON", T_L1_PON._SwiftTLASystem.self, inputs: [.ring]) { T_L1_PON() },
        .init("WL_L1_NLS", WL_L1_NLS._SwiftTLASystem.self, inputs: [.ring]) { WL_L1_NLS() },
        .init("WL_L1_NNS", WL_L1_NNS._SwiftTLASystem.self, inputs: [.ring]) { WL_L1_NNS() },
        .init("WL_L1_NON", WL_L1_NON._SwiftTLASystem.self, inputs: [.ring]) { WL_L1_NON() },
        .init("WL_L1_PLN", WL_L1_PLN._SwiftTLASystem.self, inputs: [.ring]) { WL_L1_PLN() },
        .init("WL_L1_PLS", WL_L1_PLS._SwiftTLASystem.self, inputs: [.ring]) { WL_L1_PLS() },
        .init("WL_L1_PNS", WL_L1_PNS._SwiftTLASystem.self, inputs: [.ring]) { WL_L1_PNS() },
        .init("WL_L1_PON", WL_L1_PON._SwiftTLASystem.self, inputs: [.ring]) { WL_L1_PON() },
        .init("T_O1_NNN", T_O1_NNN._SwiftTLASystem.self, inputs: [.ring]) { T_O1_NNN() },
        .init("T_O1_NON", T_O1_NON._SwiftTLASystem.self, inputs: [.ring]) { T_O1_NON() },
        .init("T_O1_PNN", T_O1_PNN._SwiftTLASystem.self, inputs: [.ring]) { T_O1_PNN() },
        .init("WO_O1_NNN", WO_O1_NNN._SwiftTLASystem.self, inputs: [.ring]) { WO_O1_NNN() },
        .init("WO_O1_NON", WO_O1_NON._SwiftTLASystem.self, inputs: [.ring]) { WO_O1_NON() },
        .init("WO_O1_PNN", WO_O1_PNN._SwiftTLASystem.self, inputs: [.ring]) { WO_O1_PNN() },
        // Holders of a dictionary of copies of a model without members, and a model owning such a holder.
        .init(T_OC_NNN._SwiftTLASystem.self, "T_OC_NNN", copies: ["ms": 2]),
        .init(T_OC_PNN._SwiftTLASystem.self, "T_OC_PNN", copies: ["ms": 2]),
        .init(WO_OC_NNN._SwiftTLASystem.self, "WO_OC_NNN", copies: ["p.ms": 2]),
        .init(WO_OC_PNN._SwiftTLASystem.self, "WO_OC_PNN", copies: ["p.ms": 2]),
        .init("T_L1_NOS", T_L1_NOS._SwiftTLASystem.self, inputs: [.ring]) { T_L1_NOS() },
        .init("T_L1_PLA", T_L1_PLA._SwiftTLASystem.self, inputs: [.ring]) { T_L1_PLA() },
        .init("T_L1_PNA", T_L1_PNA._SwiftTLASystem.self, inputs: [.ring]) { T_L1_PNA() },
        .init("T_L1_POA", T_L1_POA._SwiftTLASystem.self, inputs: [.ring]) { T_L1_POA() },
        .init("T_L1_POS", T_L1_POS._SwiftTLASystem.self, inputs: [.ring]) { T_L1_POS() },
        .init("WL_L1_NOS", WL_L1_NOS._SwiftTLASystem.self, inputs: [.ring]) { WL_L1_NOS() },
        .init("WL_L1_PLA", WL_L1_PLA._SwiftTLASystem.self, inputs: [.ring]) { WL_L1_PLA() },
        .init("WL_L1_PNA", WL_L1_PNA._SwiftTLASystem.self, inputs: [.ring]) { WL_L1_PNA() },
        .init("WL_L1_POA", WL_L1_POA._SwiftTLASystem.self, inputs: [.ring]) { WL_L1_POA() },
        .init("WL_L1_POS", WL_L1_POS._SwiftTLASystem.self, inputs: [.ring]) { WL_L1_POS() },
    ]

    @Test("The composer, the system machine and TLC agree on the graph", arguments: shapes)
    func sameGraph(_ shape: AuthorModelShape) throws {
        let composition = try #require(shape.composition(), "\(shape.name): a member the composer can't read")
        let graph = try composition.explore(maximumStates: 100_000)
        let found = graph.observed(in: composition)
        let compiled = try #require(compiledShapes.first { $0.name == shape.name })
        let generated = try compiled.graph(compiled.copies)
        let held = try #require(try ShapeFiles.golden(shape.name))
        let tlc = try ShapeGraph(held: held)
        #expect(graph.failedAsserts.isEmpty && graph.stuck.isEmpty)
        #expect(graph.overfilled.isEmpty && graph.unaccepted.isEmpty && graph.uncountable.isEmpty)
        let graphWithLabels = ComposedGraph(records: graph.states.map(composition.formal),
            starts: Set(graph.starts), edges: graph.edges.map { ($0.from, $0.step, $0.to) })
        let labelled = try StrictShapeGraph(held: held, detail: .contents)
        #expect(graphWithLabels.strict(.contents).isIsomorphic(to: labelled), "\(shape.name)")
        #expect(found.isIsomorphic(to: tlc), "\(shape.name)")
        #expect(found.isIsomorphic(to: generated), "\(shape.name)")
    }

    @Test("Fairness uses the moves already observed during exploration")
    func expandOnce() throws {
        let shape = try #require(Self.shapes.first { $0.name == "T_L1_NLN" })
        var composition = try #require(shape.composition())
        let marks = try #require(T_L1_NLN._linkedFairness)
        #expect(marks.map(\.name) == ["ring"])
        #expect(marks.map(\.strong) == [false])
        let fairness = try #require(composition.members[0].fairnessOf)
        var expansions = 0
        composition.members[0].fairnessOf = { step, member in
            if case .whole = step { expansions += 1 }
            return fairness(step, member)
        }
        let graph = try composition.explore(maximumStates: 100)
        #expect(graph.states.count > 1)
        #expect(graph.index.count == graph.states.count)
        #expect(expansions == graph.states.count)
    }

    @Test("The selected temporal claims hold under fairness and every @Reachable has a witness", arguments: shapes)
    func claims(_ shape: AuthorModelShape) throws {
        try shape.verify()
    }

    static let twins: [BrokenTwin] = [
        .init("T_L1_NLN_Broken", T_L1_NLN_Broken._SwiftTLASystem.self, inputs: [.ring],
              top: { T_L1_NLN_Broken() }, fails: { $0.heard }),
        .init("T_L1_NNN_Broken", T_L1_NNN_Broken._SwiftTLASystem.self, inputs: [.ring],
              top: { T_L1_NNN_Broken() }, fails: { $0.heard }),
        .init("T_L1_PNN_Broken", T_L1_PNN_Broken._SwiftTLASystem.self, inputs: [.ring],
              top: { T_L1_PNN_Broken() }, fails: { $0.heard }),
        .init("WL_L1_NLN_Broken", WL_L1_NLN_Broken._SwiftTLASystem.self, inputs: [.ring],
              top: { WL_L1_NLN_Broken() }, fails: { $0.heard }),
        .init("WL_L1_NNN_Broken", WL_L1_NNN_Broken._SwiftTLASystem.self, inputs: [.ring],
              top: { WL_L1_NNN_Broken() }, fails: { $0.heard }),
        .init("WL_L1_PNN_Broken", WL_L1_PNN_Broken._SwiftTLASystem.self, inputs: [.ring],
              top: { WL_L1_PNN_Broken() }, fails: { $0.heard }),
        .init("T_O1_NNN_Broken", T_O1_NNN_Broken._SwiftTLASystem.self, inputs: [.ring],
              top: { T_O1_NNN_Broken() }, fails: { $0.heard }),
        .init("T_O1_NON_Broken", T_O1_NON_Broken._SwiftTLASystem.self, inputs: [.ring],
              top: { T_O1_NON_Broken() }, fails: { $0.heard }),
        .init("T_O1_PNN_Broken", T_O1_PNN_Broken._SwiftTLASystem.self, inputs: [.ring],
              top: { T_O1_PNN_Broken() }, fails: { $0.heard }),
        .init("WO_O1_NNN_Broken", WO_O1_NNN_Broken._SwiftTLASystem.self, inputs: [.ring],
              top: { WO_O1_NNN_Broken() }, fails: { $0.heard }),
        .init("WO_O1_NON_Broken", WO_O1_NON_Broken._SwiftTLASystem.self, inputs: [.ring],
              top: { WO_O1_NON_Broken() }, fails: { $0.heard }),
        .init("WO_O1_PNN_Broken", WO_O1_PNN_Broken._SwiftTLASystem.self, inputs: [.ring],
              top: { WO_O1_PNN_Broken() }, fails: { $0.heard }),
        // A member's own claim, judged through its holder's value and named by where the member sits.
        .init("T_O1_MemberClaim_Broken", T_O1_MemberClaim_Broken._SwiftTLASystem.self, inputs: [.ring],
              claim: "m.neverRung", top: { T_O1_MemberClaim_Broken() }, fails: { $0.m.rung }),
    ]

    @Test("The authored first failure agrees with the typed invariant witness", arguments: twins)
    func brokenTwin(_ twin: BrokenTwin) throws {
        let composition = try #require(twin.composition(), "\(twin.name): a member the composer can't read")
        let graph = try composition.explore(maximumStates: 100_000)
        let arrival = try graph.states.firstIndex(where: twin.fails)
        let first = try #require(arrival)
        let path = try twin.systemTrace()
        try #require(path.count > 1)
        let rows = graph.states.map { ShapeGraph.observe(composed: composition.formal($0)) }
        #expect(path.last == rows[first], "\(twin.name)")
        // The typed check supplies the concrete prefix. Check every retained
        // physical step against the composer's authored arrival order.
        var source = try #require(graph.starts.first)
        #expect(rows[source] == path[0])
        for observation in path.dropFirst() {
            let broken = try twin.fails(graph.states[source])
            #expect(!broken)
            let outgoing = graph.edges.filter { $0.from == source && rows[$0.to] == observation }
            try #require(outgoing.count == 1)
            let edge = try #require(outgoing.first)
            #expect(!edge.step.isEmpty)
            source = edge.to
        }
        #expect(source == first)
        #expect(try twin.fails(graph.states[source]))
    }

    /// Owned shapes whose member's process is `@Unfair` (UnfairMemberFixtures): a single member, a member two levels
    /// down and a dictionary of copies.
    static let unfairTwins: [UnfairTwin] = [
        .init(T_O1_PNN_Unfair._SwiftTLASystem.self, "T_O1_PNN_Unfair",
              shape: .init("T_O1_PNN_Unfair", T_O1_PNN_Unfair._SwiftTLASystem.self, inputs: [.ring]) { T_O1_PNN_Unfair() }),
        .init(WO_O1_PNN_Unfair._SwiftTLASystem.self, "WO_O1_PNN_Unfair",
              shape: .init("WO_O1_PNN_Unfair", WO_O1_PNN_Unfair._SwiftTLASystem.self, inputs: [.ring]) { WO_O1_PNN_Unfair() }),
        .init(T_OC_PNN_Unfair._SwiftTLASystem.self, "T_OC_PNN_Unfair", copies: ["ms": 2],
              shape: .init(T_OC_PNN_Unfair._SwiftTLASystem.self, "T_OC_PNN_Unfair", copies: ["ms": 2])),
    ]

    @Test("An unfair member violates settles on the retained export graph", arguments: unfairTwins)
    func unfairMember(_ twin: UnfairTwin) throws {
        let composition = try #require(twin.shape.composition(), "\(twin.shape.name): a member the composer can't read")
        let graph = try composition.explore(maximumStates: 100_000)
        #expect(graph.states.count > 1)
        #expect(graph.failedAsserts.isEmpty && graph.unaccepted.isEmpty && graph.overfilled.isEmpty)
        #expect(graph.uncountable.isEmpty)
        // Dropping one fairness mark changes the claim, not the physical graph.
        try #require(twin.shape.name.hasSuffix("_Unfair"))
        let fair = String(twin.shape.name.dropLast("_Unfair".count))
        // The dictionary fixture's MemberID constants carry the Swift member type name.
        // Match the two domains by ordinal, preserving which copy each delivery identified.
        let held = try #require(try ShapeFiles.golden(fair))
        let expected = try ShapeGraph(held: Set(held.map { line in
            line.replacingOccurrences(of: "M_PNN1", with: "M_PNN_Unfair1")
                .replacingOccurrences(of: "M_PNN2", with: "M_PNN_Unfair2")
        }))
        let raw = graph.observed(in: composition)
        #expect(raw.isIsomorphic(to: expected))
        try twin.verify()
    }
}

/// A shape's broken twin (AuthorModelCheckFixtures), checked using the composer and the system machine.
struct BrokenTwin: Sendable, CustomTestStringConvertible {
    let name: String
    let composition: @Sendable () -> LinkedComposition?
    let fails: @Sendable (LinkedState) throws -> Bool
    let systemTrace: @Sendable () throws -> [[String]]
    var testDescription: String { name }

    init<Top: _LinkedComposable, Spec: SystemSpecification>(
        _ name: String, _: Spec.Type, inputs: [Top._Action], claim: String = "neverHeard",
        top: @escaping @Sendable () -> Top, fails: @escaping @Sendable (Top) -> Bool
    ) where Top._Action: Sendable,
            Spec.Configuration == EmptyModelConfiguration, Spec.Property: CaseIterable {
        self.name = name
        composition = { LinkedComposition(composing: top(), inputs: inputs.map(Top._linkedInput)) }
        self.fails = { state in
            let root = try #require(state.values.first?.base as? LinkedKeyed<Top>)
            return fails(root.value)
        }
        systemTrace = {
            typealias System = SystemMachine<Spec>
            let report = try CheckRequest<System>(name, checking: Set(System.Property.allCases), deadlock: nil,
                starts: { _ in try System.initialMachines(copies: [:]) })
                .checkReport(maximumStates: 100_000)
            guard case .counterexample(let counterexample) = report.outcome else {
                Issue.record("Expected an invariant failure for \(name).\(claim)")
                return []
            }
            let property = try #require(System.claimSwiftNames.first { $0.value == claim }?.key)
            #expect(counterexample.violations == [.invariant(property)])
            #expect(counterexample.trace.first?.action == nil)
            #expect(counterexample.trace.dropFirst().allSatisfy { $0.action != nil })
            let start = try #require(try System.initialMachines(copies: [:]).first)
            return try counterexample.trace.map { ShapeGraph.observe(swift: try start.formalProjection(of: $0.state)) }
        }
    }
}

/// An owned shape whose member's process is unfair, checked using the composer and the system machine.
struct UnfairTwin: Sendable, CustomTestStringConvertible {
    let shape: AuthorModelShape
    let verify: @Sendable () throws -> Void
    var testDescription: String { shape.name }

    init<Spec: SystemSpecification>(_: Spec.Type, _ name: String, copies: [String: Int] = [:], shape: AuthorModelShape)
    where Spec.Configuration == EmptyModelConfiguration, Spec.Property: CaseIterable {
        self.shape = shape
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
            let result = try #require(graph.temporalResults[settles])
            #expect(result.status == .violated)
            let behavior = try #require(result.witness)
            #expect(!behavior.cycleActions.isEmpty && behavior.cycle.count == behavior.cycleActions.count + 1)
            #expect(behavior.cycle.first == behavior.cycle.last)
        }
    }
}
