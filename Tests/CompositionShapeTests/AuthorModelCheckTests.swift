@testable import SwiftTLA
import Testing

/// A composed model checked by the composed `Checker` (Sources/EngineModels/Checker.swift) through the library's
/// outer edge, reading the author's structs through the link composer alone (`CompositionSide`): no system machine.
typealias AuthorModelRun = ComposedCheck<CompositionSide>

extension ComposedCheck where Side == CompositionSide {
    init(_ composition: LinkedComposition, budget: Int) throws {
        try self.init(CompositionSide(composition, checkDeadlock: true), budget: budget)
    }

    /// Project the rows the Checker retained, including moves to previously seen states.
    func graph() -> ShapeGraph {
        let edges = stored.indices.flatMap { source in
            (exploredGraph.offsets[source]..<exploredGraph.offsets[source + 1]).map { edge in
                (source, exploredGraph.targets[edge] - 1)
            }
        }
        return ShapeGraph(states: stored.map { ShapeGraph.observe(composed: side.composition.formal($0)) },
                          starts: Set(exploredGraph.initial.map { $0 - 1 }), edges: edges)
    }
}

struct AuthorModelShape: Sendable, CustomTestStringConvertible {
    let name: String
    let composition: @Sendable () -> LinkedComposition?
    var testDescription: String { name }

    init<Top: _LinkedComposable>(_ name: String, _ top: @escaping @Sendable () -> Top, inputs: [Top._Action])
    where Top._Action: Sendable {
        self.name = name
        composition = { LinkedComposition(composing: top(), inputs: inputs.map(Top._linkedInput)) }
    }

    /// A shape holding copies, with `copies` ids in each dictionary's pool: its inputs are every input at the start,
    /// a copy's id ranging over the pool (`ComposedShape`).
    init<Spec: SystemSpecification>(_: Spec.Type, _ name: String, copies: [String: Int])
    where Spec.Model: _LinkedComposable, Spec.Model._Input == SystemMachine<Spec>.Action,
          Spec.Configuration == EmptyModelConfiguration {
        self.name = name
        composition = {
            guard let start = try? SystemMachine<Spec>.initialMachines(copies: copies).first,
                  let model = try? start._systemModel(),
                  let inputs = try? start.withIDPools({
                      try Spec.inputs(at: start.snapshot.members, configuration: start.snapshot.configuration)
                          .map(\.action)
                  })
            else { return nil }
            return LinkedComposition(composing: model, inputs: inputs)
        }
    }
}

@Suite("The composed Checker checks a composed model through the composer alone")
struct AuthorModelCheckTests {
    /// The linked members include processes that await a reply and actions that both send and emit.
    /// The catalog supplies the system machine graph for each of these shapes.
    static let shapes: [AuthorModelShape] = [
        .init("T_L1_NLN", { T_L1_NLN() }, inputs: [.ring]),
        .init("T_L1_NNN", { T_L1_NNN() }, inputs: [.ring]),
        .init("T_L1_PNN", { T_L1_PNN() }, inputs: [.ring]),
        .init("WL_L1_NLN", { WL_L1_NLN() }, inputs: [.ring]),
        .init("WL_L1_NNN", { WL_L1_NNN() }, inputs: [.ring]),
        .init("WL_L1_PNN", { WL_L1_PNN() }, inputs: [.ring]),
        .init("T_L1_NLS", { T_L1_NLS() }, inputs: [.ring]),
        .init("T_L1_NNS", { T_L1_NNS() }, inputs: [.ring]),
        .init("T_L1_NON", { T_L1_NON() }, inputs: [.ring]),
        .init("T_L1_PLN", { T_L1_PLN() }, inputs: [.ring]),
        .init("T_L1_PLS", { T_L1_PLS() }, inputs: [.ring]),
        .init("T_L1_PNS", { T_L1_PNS() }, inputs: [.ring]),
        .init("T_L1_PON", { T_L1_PON() }, inputs: [.ring]),
        .init("WL_L1_NLS", { WL_L1_NLS() }, inputs: [.ring]),
        .init("WL_L1_NNS", { WL_L1_NNS() }, inputs: [.ring]),
        .init("WL_L1_NON", { WL_L1_NON() }, inputs: [.ring]),
        .init("WL_L1_PLN", { WL_L1_PLN() }, inputs: [.ring]),
        .init("WL_L1_PLS", { WL_L1_PLS() }, inputs: [.ring]),
        .init("WL_L1_PNS", { WL_L1_PNS() }, inputs: [.ring]),
        .init("WL_L1_PON", { WL_L1_PON() }, inputs: [.ring]),
        .init("T_O1_NNN", { T_O1_NNN() }, inputs: [.ring]),
        .init("T_O1_NON", { T_O1_NON() }, inputs: [.ring]),
        .init("T_O1_PNN", { T_O1_PNN() }, inputs: [.ring]),
        .init("WO_O1_NNN", { WO_O1_NNN() }, inputs: [.ring]),
        .init("WO_O1_NON", { WO_O1_NON() }, inputs: [.ring]),
        .init("WO_O1_PNN", { WO_O1_PNN() }, inputs: [.ring]),
        // Holders of a dictionary of copies of a model without members, and a model owning such a holder.
        .init(T_OC_NNN._SwiftTLASystem.self, "T_OC_NNN", copies: ["ms": 2]),
        .init(T_OC_PNN._SwiftTLASystem.self, "T_OC_PNN", copies: ["ms": 2]),
        .init(WO_OC_NNN._SwiftTLASystem.self, "WO_OC_NNN", copies: ["p.ms": 2]),
        .init(WO_OC_PNN._SwiftTLASystem.self, "WO_OC_PNN", copies: ["p.ms": 2]),
        .init("T_L1_NOS", { T_L1_NOS() }, inputs: [.ring]),
        .init("T_L1_PLA", { T_L1_PLA() }, inputs: [.ring]),
        .init("T_L1_PNA", { T_L1_PNA() }, inputs: [.ring]),
        .init("T_L1_POA", { T_L1_POA() }, inputs: [.ring]),
        .init("T_L1_POS", { T_L1_POS() }, inputs: [.ring]),
        .init("WL_L1_NOS", { WL_L1_NOS() }, inputs: [.ring]),
        .init("WL_L1_PLA", { WL_L1_PLA() }, inputs: [.ring]),
        .init("WL_L1_PNA", { WL_L1_PNA() }, inputs: [.ring]),
        .init("WL_L1_POA", { WL_L1_POA() }, inputs: [.ring]),
        .init("WL_L1_POS", { WL_L1_POS() }, inputs: [.ring]),
    ]

    @Test("The composer, the system machine and TLC agree on the graph", arguments: shapes)
    func sameGraph(_ shape: AuthorModelShape) throws {
        let composition = try #require(shape.composition(), "\(shape.name): a member the composer can't read")
        let run = try AuthorModelRun(composition, budget: 100_000)
        let found = run.graph()
        let explored = try composition.explore()
        let compiled = try #require(compiledShapes.first { $0.name == shape.name })
        let generated = try compiled.graph(compiled.copies)
        let tlc = try ShapeGraph(held: #require(try ShapeFiles.golden(shape.name)))
        let line = """
            \(shape.name): verdict \(run.verdict ?? "none"); temporal \(run.temporal); \
            fairness \(run.side.conditions.map(\.name)); Checker \(found.states.count) states \
            \(found.edgeCount) edges; composer \(explored.states.count) states \(Set(explored.edges.map { "\($0.from)>\($0.to)" }).count) edges; \
            generated \(generated.states.count) states \(generated.edgeCount) edges; \
            TLC \(tlc.states.count) states \(tlc.edgeCount) edges
            """
        // Every shape settles under the fairness the export promises.
        #expect(run.verdict == "holds", "\(line)")
        #expect(run.temporal["\(shape.name).settles"] == .satisfied, "\(line)")
        #expect(run.temporal.values.allSatisfy { $0 == .satisfied }, "\(line)")
        #expect(run.findings?.lead == 0 && run.findings?.leadStop == 0, "\(line)")
        #expect(found.states.count == explored.states.count, "\(line)")
        #expect(found.isIsomorphic(to: tlc), "\(line)")
        #expect(found.isIsomorphic(to: generated), "\(line)")
    }

    @Test("Fairness uses the moves already observed during exploration")
    func expandOnce() throws {
        let shape = try #require(Self.shapes.first { $0.name == "T_L1_NLN" })
        var composition = try #require(shape.composition())
        let fairness = try #require(composition.members[0].fairnessOf)
        var expansions = 0
        composition.members[0].fairnessOf = { step, member in
            if case .whole = step { expansions += 1 }
            return fairness(step, member)
        }
        let run = try AuthorModelRun(composition, budget: 100)
        #expect(run.temporal["T_L1_NLN.settles"] == .satisfied)
        #expect(run.stored.count > 1)
        #expect(run.graph().states.count == run.stored.count)
        #expect(expansions == run.stored.count)
    }

    @Test("Each claim is named by where its model sits, and every @Reachable is reached", arguments: shapes)
    func claims(_ shape: AuthorModelShape) throws {
        let composition = try #require(shape.composition())
        let run = try AuthorModelRun(composition, budget: 100_000)
        let names = run.side.claims.map(\.name)
        #expect(names.starts(with: ["\(shape.name).done", "\(shape.name).settles"]), "\(names)")
        #expect(run.side.goals.contains("\(shape.name).done"), "\(names)")
        for goal in run.side.goals {
            #expect(run.goalWitnesses[goal] != nil, "\(goal) is never reached")
        }
    }

    static let twins: [BrokenTwin] = [
        .init("T_L1_NLN_Broken", T_L1_NLN_Broken._SwiftTLASystem.self, inputs: [.ring]) { T_L1_NLN_Broken() },
        .init("T_L1_NNN_Broken", T_L1_NNN_Broken._SwiftTLASystem.self, inputs: [.ring]) { T_L1_NNN_Broken() },
        .init("T_L1_PNN_Broken", T_L1_PNN_Broken._SwiftTLASystem.self, inputs: [.ring]) { T_L1_PNN_Broken() },
        .init("WL_L1_NLN_Broken", WL_L1_NLN_Broken._SwiftTLASystem.self, inputs: [.ring]) { WL_L1_NLN_Broken() },
        .init("WL_L1_NNN_Broken", WL_L1_NNN_Broken._SwiftTLASystem.self, inputs: [.ring]) { WL_L1_NNN_Broken() },
        .init("WL_L1_PNN_Broken", WL_L1_PNN_Broken._SwiftTLASystem.self, inputs: [.ring]) { WL_L1_PNN_Broken() },
        .init("T_O1_NNN_Broken", T_O1_NNN_Broken._SwiftTLASystem.self, inputs: [.ring]) { T_O1_NNN_Broken() },
        .init("T_O1_NON_Broken", T_O1_NON_Broken._SwiftTLASystem.self, inputs: [.ring]) { T_O1_NON_Broken() },
        .init("T_O1_PNN_Broken", T_O1_PNN_Broken._SwiftTLASystem.self, inputs: [.ring]) { T_O1_PNN_Broken() },
        .init("WO_O1_NNN_Broken", WO_O1_NNN_Broken._SwiftTLASystem.self, inputs: [.ring]) { WO_O1_NNN_Broken() },
        .init("WO_O1_NON_Broken", WO_O1_NON_Broken._SwiftTLASystem.self, inputs: [.ring]) { WO_O1_NON_Broken() },
        .init("WO_O1_PNN_Broken", WO_O1_PNN_Broken._SwiftTLASystem.self, inputs: [.ring]) { WO_O1_PNN_Broken() },
        // A member's own claim, judged through its holder's value and named by where the member sits.
        .init("T_O1_MemberClaim_Broken", T_O1_MemberClaim_Broken._SwiftTLASystem.self, inputs: [.ring],
              claim: "m.neverRung") { T_O1_MemberClaim_Broken() },
    ]

    @Test("The composer and the system machine agree on the invariant trace length", arguments: twins)
    func brokenTwin(_ twin: BrokenTwin) throws {
        let composition = try #require(twin.composition(), "\(twin.name): a member the composer can't read")
        let run = try AuthorModelRun(composition, budget: 100_000)
        let count = try twin.systemTrace()
        let line = "\(twin.name): Checker \(run.verdict ?? "none"), broken \(run.violated), " +
            "trace \(run.trace.count); system trace \(count)"
        guard run.verdict == "broken" else { Issue.record("\(line)"); return }
        #expect(run.violated == ["\(twin.name).\(twin.claim)"], "\(line)")
        // Both traces end at the arrival that broke the claim.
        #expect(run.trace.count == count, "\(line)")
    }

    /// Owned shapes whose member's process is `@Unfair` (UnfairMemberFixtures): a single member, a member two levels
    /// down and a dictionary of copies.
    static let unfairTwins: [UnfairTwin] = [
        .init(T_O1_PNN_Unfair._SwiftTLASystem.self, "T_O1_PNN_Unfair",
              shape: .init("T_O1_PNN_Unfair", { T_O1_PNN_Unfair() }, inputs: [.ring])),
        .init(WO_O1_PNN_Unfair._SwiftTLASystem.self, "WO_O1_PNN_Unfair",
              shape: .init("WO_O1_PNN_Unfair", { WO_O1_PNN_Unfair() }, inputs: [.ring])),
        .init(T_OC_PNN_Unfair._SwiftTLASystem.self, "T_OC_PNN_Unfair", copies: ["ms": 2],
              shape: .init(T_OC_PNN_Unfair._SwiftTLASystem.self, "T_OC_PNN_Unfair", copies: ["ms": 2])),
    ]

    @Test("The composer, the system machine and TLC agree when an unfair process violates settles", arguments: unfairTwins)
    func unfairMember(_ twin: UnfairTwin) throws {
        let composition = try #require(twin.shape.composition(), "\(twin.shape.name): a member the composer can't read")
        let run = try AuthorModelRun(composition, budget: 100_000)
        let line = "\(twin.shape.name): Checker \(run.verdict ?? "none"), temporal \(run.temporal)"
        #expect(run.temporal["\(twin.shape.name).settles"] == .violated, "\(line)")
        let systemReport = try twin.systemReport()
        #expect(systemReport.contains("settles violated"), "\(line); system: \(systemReport)")
    }
}

/// A shape's broken twin (AuthorModelCheckFixtures), checked using the composer and the system machine.
struct BrokenTwin: Sendable, CustomTestStringConvertible {
    let name: String
    /// The claim that breaks, as the holder names it.
    let claim: String
    let composition: @Sendable () -> LinkedComposition?
    /// The length of the system machine's counterexample, in states.
    let systemTrace: @Sendable () throws -> Int
    var testDescription: String { name }

    init<Top: _LinkedComposable, Spec: SystemSpecification>(
        _ name: String, _: Spec.Type, inputs: [Top._Action], claim: String = "neverHeard",
        _ top: @escaping @Sendable () -> Top
    ) where Top._Action: Sendable,
            Spec.Configuration == EmptyModelConfiguration, Spec.Property: CaseIterable {
        self.name = name
        self.claim = claim
        composition = { LinkedComposition(composing: top(), inputs: inputs.map(Top._linkedInput)) }
        systemTrace = {
            typealias System = SystemMachine<Spec>
            let report = try CheckRequest<System>(name, checking: Set(System.Property.allCases), deadlock: nil,
                starts: { _ in .init(states: try System.initialMachines(copies: [:]), failures: []) })
                .checkReport(maximumStates: 100_000)
            guard case .counterexample(let counterexample) = report.outcome else { return -1 }
            return counterexample.trace.count
        }
    }
}

/// An owned shape whose member's process is unfair, checked using the composer and the system machine.
struct UnfairTwin: Sendable, CustomTestStringConvertible {
    let shape: AuthorModelShape
    /// The system machine's verdict on each claim.
    let systemReport: @Sendable () throws -> String
    var testDescription: String { shape.name }

    init<Spec: SystemSpecification>(_: Spec.Type, _ name: String, copies: [String: Int] = [:], shape: AuthorModelShape)
    where Spec.Configuration == EmptyModelConfiguration, Spec.Property: CaseIterable {
        self.shape = shape
        systemReport = {
            typealias System = SystemMachine<Spec>
            let report = try CheckRequest<System>(name, checking: Set(System.Property.allCases), deadlock: nil,
                starts: { _ in .init(states: try System.initialMachines(copies: copies), failures: []) })
                .checkReport(maximumStates: 100_000)
            return report.propertyResults.map { "\($0.key) \($0.value.observed.map { "\($0)" } ?? "none")" }
                .sorted().joined(separator: ", ")
        }
    }
}
