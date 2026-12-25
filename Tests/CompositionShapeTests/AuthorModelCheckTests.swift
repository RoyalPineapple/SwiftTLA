@testable import SwiftTLA
import Testing

extension LinkedCheck {
    /// The run's graph, observed as the shape tests observe TLC's (`ShapeGraph`).
    var graph: ShapeGraph {
        ShapeGraph(states: (0..<stateCount).map { ShapeGraph.observe(composed: formal($0 + 1)) },
                   starts: Set(starts.map { $0 - 1 }), edges: edges.map { ($0.from - 1, $0.to - 1) })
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
}

@Suite("The composed Checker checks a composed model through the composer alone")
struct AuthorModelCheckTests {
    /// The shapes whose every model the composer can read: holders of `@Linked` members whose members await nothing,
    /// and holders of `@Owned` members. NEEDS: an owned holder's key and formal record still go
    /// through `_OwnedHolding` (the system machine).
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
    ]

    /// Linked shapes with a member the composer can't read yet (`_LinkWiring.unread`): it awaits, or it both says and sends.
    /// NEEDS: `_LinkedComposable` on those members (links thread). A shape that starts composing fails here, so it
    /// moves to `shapes`.
    static let unread: [AuthorModelShape] = [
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

    @Test("The Checker's graph is the composer's, today's #check's and TLC's", arguments: shapes)
    func sameGraph(_ shape: AuthorModelShape) throws {
        let composition = try #require(shape.composition(), "\(shape.name): a member the composer can't read")
        let run = try LinkedCheck(composition, maximumStates: 100_000)
        let found = run.graph
        let explored = composition.explore()
        let today = try compiledShapes.first { $0.name == shape.name }.map { try $0.graph(nil) }
        let tlc = try ShapeFiles.golden(shape.name).map(ShapeGraph.init(held:))
        let line = """
            \(shape.name): verdict \(run.verdict.map { "\($0)" } ?? "none"); Checker \(found.states.count) states \
            \(found.edgeCount) edges; composer \(explored.states.count) states \(Set(explored.edges.map { "\($0.from)>\($0.to)" }).count) edges; \
            today \(today.map { "\($0.states.count) states \($0.edgeCount) edges" } ?? "-"); \
            TLC \(tlc.map { "\($0.states.count) states \($0.edgeCount) edges" } ?? "-")
            """
        #expect(run.verdict == .holds, "\(line)")
        #expect(found.states.count == explored.states.count, "\(line)")
        if let tlc { #expect(found.isIsomorphic(to: tlc), "\(line)") }
        if let today { #expect(found.isIsomorphic(to: today), "\(line)") }
    }

    @Test("Each claim is named by where its model sits, and every @Reachable is reached", arguments: shapes)
    func claims(_ shape: AuthorModelShape) throws {
        let composition = try #require(shape.composition())
        let run = try LinkedCheck(composition, maximumStates: 100_000)
        let names = run.claims.map(\.name)
        #expect(names.starts(with: ["\(shape.name).done", "\(shape.name).settles"]), "\(names)")
        for claim in run.claims where claim.kind == .reachable {
            #expect(run.reached(claim.name), "\(claim.name) is never reached")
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

    @Test("A broken invariant breaks in the Checker as it breaks in today's #check", arguments: twins)
    func brokenTwin(_ twin: BrokenTwin) throws {
        let composition = try #require(twin.composition(), "\(twin.name): a member the composer can't read")
        let run = try LinkedCheck(composition, maximumStates: 100_000)
        let today = try twin.todaysTrace()
        let line = "\(twin.name): Checker \(run.verdict.map { "\($0)" } ?? "none"), broken \(run.broken), " +
            "trace \(run.trace.count); today trace \(today)"
        guard case .broken = run.verdict else { Issue.record("\(line)"); return }
        #expect(run.broken == ["\(twin.name).\(twin.claim)"], "\(line)")
        // Both traces end at the arrival that broke the claim.
        #expect(run.trace.count == today, "\(line)")
    }

    @Test("A shape with a member the composer can't read is not composed", arguments: unread)
    func notComposed(_ shape: AuthorModelShape) {
        #expect(shape.composition() == nil)
    }
}

/// A shape's broken twin (AuthorModelCheckFixtures), checked by the composed Checker and by today's search over the
/// system machine.
struct BrokenTwin: Sendable, CustomTestStringConvertible {
    let name: String
    /// The claim that breaks, as the holder names it.
    let claim: String
    let composition: @Sendable () -> LinkedComposition?
    /// The length of today's counterexample, in states.
    let todaysTrace: @Sendable () throws -> Int
    var testDescription: String { name }

    init<Top: _LinkedComposable, Spec: SystemSpecification>(
        _ name: String, _: Spec.Type, inputs: [Top._Action], claim: String = "neverHeard",
        _ top: @escaping @Sendable () -> Top
    ) where Top._Action: Sendable,
            Spec.Configuration == EmptyModelConfiguration, Spec.Property: CaseIterable {
        self.name = name
        self.claim = claim
        composition = { LinkedComposition(composing: top(), inputs: inputs.map(Top._linkedInput)) }
        todaysTrace = {
            typealias System = SystemMachine<Spec>
            let report = try CheckRequest<System>(name, checking: Set(System.Property.allCases), deadlock: nil,
                starts: { _ in .init(states: try System.initialMachines(copies: [:]), failures: []) })
                .checkReport(maximumStates: 100_000)
            guard case .counterexample(let counterexample) = report.outcome else { return -1 }
            return counterexample.trace.count
        }
    }
}
