import Foundation
@testable import SwiftTLA
import Testing

/// A model that holds members is one model of the one model protocol (`_LinkedModel`), which the macro writes onto the
/// author's struct: a holder of owned members, of linked members, or of linked copies. The link composer, which checks
/// systems of such models, explores the struct's own turns and inputs, and each linked member's and copy's; its graph
/// must be TLC's graph of the shape's export.
@Suite("A model holding members is a _LinkedModel whose composed graph is TLC's")
struct OneModelProtocolTests {
    /// Every shape whose models hold only owned members, none of which holds a link.
    static let shapes: [OwnedShape] = [
        .init(T_O1_NNN._SwiftTLASystem.self, "T_O1_NNN", { T_O1_NNN() }), .init(T_O1_NON._SwiftTLASystem.self, "T_O1_NON", { T_O1_NON() }),
        .init(T_O1_PNN._SwiftTLASystem.self, "T_O1_PNN", { T_O1_PNN() }), .init(WO_O1_NNN._SwiftTLASystem.self, "WO_O1_NNN", { WO_O1_NNN() }),
        .init(WO_O1_NON._SwiftTLASystem.self, "WO_O1_NON", { WO_O1_NON() }), .init(WO_O1_PNN._SwiftTLASystem.self, "WO_O1_PNN", { WO_O1_PNN() }),
        // Holders of a dictionary of copies of a model without members, and models owning such a holder.
        .init(T_OC_NNN._SwiftTLASystem.self, "T_OC_NNN", { T_OC_NNN() }, copies: ["ms": 2], inPlace: true),
        .init(T_OC_PNN._SwiftTLASystem.self, "T_OC_PNN", { T_OC_PNN() }, copies: ["ms": 2], inPlace: true),
        .init(WO_OC_NNN._SwiftTLASystem.self, "WO_OC_NNN", { WO_OC_NNN() }, copies: ["p.ms": 2], inPlace: true),
        .init(WO_OC_PNN._SwiftTLASystem.self, "WO_OC_PNN", { WO_OC_PNN() }, copies: ["p.ms": 2], inPlace: true),
        // A holder of such copies held on a link: each step waits for room for what it says to its holder.
        .init(WL_OC_NNN._SwiftTLASystem.self, "WL_OC_NNN", { WL_OC_NNN() }, copies: ["p.ms": 2], inPlace: true),
        .init(WL_OC_PNN._SwiftTLASystem.self, "WL_OC_PNN", { WL_OC_PNN() }, copies: ["p.ms": 2], inPlace: true),
        // Copies that hold an owned member of their own. The gate refuses their export (copies that hold members), so
        // TLC has no graph of them. Each copy's owned Bell rings inside the copy's own action, so by hand each graph is
        // TLC's graph of the same shape with copies without members, once the Bell's fields are left out
        // (`OwnedShape.sibling`).
        .init(T_OC_NON._SwiftTLASystem.self, "T_OC_NON", { T_OC_NON() }, copies: ["ms": 2], inPlace: true, sibling: "T_OC_NNN"),
        .init(T_OC_PON._SwiftTLASystem.self, "T_OC_PON", { T_OC_PON() }, copies: ["ms": 2], inPlace: true, sibling: "T_OC_PNN"),
        .init(WO_OC_NON._SwiftTLASystem.self, "WO_OC_NON", { WO_OC_NON() }, copies: ["p.ms": 2], inPlace: true, sibling: "WO_OC_NNN"),
        .init(WO_OC_PON._SwiftTLASystem.self, "WO_OC_PON", { WO_OC_PON() }, copies: ["p.ms": 2], inPlace: true, sibling: "WO_OC_PNN"),
        .init(WL_OC_NON._SwiftTLASystem.self, "WL_OC_NON", { WL_OC_NON() }, copies: ["p.ms": 2], inPlace: true, sibling: "WL_OC_NNN"),
        .init(WL_OC_PON._SwiftTLASystem.self, "WL_OC_PON", { WL_OC_PON() }, copies: ["p.ms": 2], inPlace: true, sibling: "WL_OC_PNN"),
        // Copies given their holder's link (`M(svc: \Self.$svc)`) beside it: what a copy sends on the link is the
        // holder's send (`_LinkedHolding.forward`). The gate refuses their export (copies that hold members), so TLC
        // has no graph of them: each count is by hand (`OwnedShape.counts`), from a model of the export's rules
        // (copies-new-path/handcount-shapes.py in the project files) that gives TLC's counts for every T, WO and WL
        // shape of O1 (NNS to POA) and of OC (NNN, PNN). A copy that also owns a Bell
        // (NOS, POS, POA) has, without the Bell's fields, the graph of the same shape with copies without it (`like`):
        // the Bell rings inside the copy's own action and says `rang` to the copy inside that step.
        .init(T_OC_NNS._SwiftTLASystem.self, "T_OC_NNS", { T_OC_NNS() }, copies: ["ms": 2], inPlace: true, counts: (11, 13)),
        .init(WO_OC_NNS._SwiftTLASystem.self, "WO_OC_NNS", { WO_OC_NNS() }, copies: ["p.ms": 2], inPlace: true, counts: (11, 13)),
        .init(WL_OC_NNS._SwiftTLASystem.self, "WL_OC_NNS", { WL_OC_NNS() }, copies: ["p.ms": 2], inPlace: true, counts: (35, 58)),
        .init(T_OC_PNS._SwiftTLASystem.self, "T_OC_PNS", { T_OC_PNS() }, copies: ["ms": 2], inPlace: true, counts: (25, 37)),
        .init(WO_OC_PNS._SwiftTLASystem.self, "WO_OC_PNS", { WO_OC_PNS() }, copies: ["p.ms": 2], inPlace: true, counts: (25, 37)),
        .init(WL_OC_PNS._SwiftTLASystem.self, "WL_OC_PNS", { WL_OC_PNS() }, copies: ["p.ms": 2], inPlace: true, counts: (67, 131)),
        .init(T_OC_PNA._SwiftTLASystem.self, "T_OC_PNA", { T_OC_PNA() }, copies: ["ms": 2], inPlace: true, counts: (33, 46)),
        .init(WO_OC_PNA._SwiftTLASystem.self, "WO_OC_PNA", { WO_OC_PNA() }, copies: ["p.ms": 2], inPlace: true, counts: (33, 46)),
        .init(WL_OC_PNA._SwiftTLASystem.self, "WL_OC_PNA", { WL_OC_PNA() }, copies: ["p.ms": 2], inPlace: true, counts: (59, 95)),
        .init(T_OC_NOS._SwiftTLASystem.self, "T_OC_NOS", { T_OC_NOS() }, copies: ["ms": 2], inPlace: true, counts: (11, 13), like: "T_OC_NNS"),
        .init(WO_OC_NOS._SwiftTLASystem.self, "WO_OC_NOS", { WO_OC_NOS() }, copies: ["p.ms": 2], inPlace: true, counts: (11, 13), like: "WO_OC_NNS"),
        .init(WL_OC_NOS._SwiftTLASystem.self, "WL_OC_NOS", { WL_OC_NOS() }, copies: ["p.ms": 2], inPlace: true, counts: (35, 58), like: "WL_OC_NNS"),
        .init(T_OC_POS._SwiftTLASystem.self, "T_OC_POS", { T_OC_POS() }, copies: ["ms": 2], inPlace: true, counts: (25, 37), like: "T_OC_PNS"),
        .init(WO_OC_POS._SwiftTLASystem.self, "WO_OC_POS", { WO_OC_POS() }, copies: ["p.ms": 2], inPlace: true, counts: (25, 37), like: "WO_OC_PNS"),
        .init(WL_OC_POS._SwiftTLASystem.self, "WL_OC_POS", { WL_OC_POS() }, copies: ["p.ms": 2], inPlace: true, counts: (67, 131), like: "WL_OC_PNS"),
        .init(T_OC_POA._SwiftTLASystem.self, "T_OC_POA", { T_OC_POA() }, copies: ["ms": 2], inPlace: true, counts: (33, 46), like: "T_OC_PNA"),
        .init(WO_OC_POA._SwiftTLASystem.self, "WO_OC_POA", { WO_OC_POA() }, copies: ["p.ms": 2], inPlace: true, counts: (33, 46), like: "WO_OC_PNA"),
        .init(WL_OC_POA._SwiftTLASystem.self, "WL_OC_POA", { WL_OC_POA() }, copies: ["p.ms": 2], inPlace: true, counts: (59, 95), like: "WL_OC_PNA"),
        // Holders of one linked member. Not yet: a member that holds an owned member and a given link (NOS, POS,
        // POA), or that awaits its given link's answer (PNA, PLA).
        .init(T_L1_NNN._SwiftTLASystem.self, "T_L1_NNN"),
        .init(T_L1_NNS._SwiftTLASystem.self, "T_L1_NNS"),
        .init(T_L1_NON._SwiftTLASystem.self, "T_L1_NON"),
        .init(T_L1_NLN._SwiftTLASystem.self, "T_L1_NLN"),
        .init(T_L1_NLS._SwiftTLASystem.self, "T_L1_NLS"),
        .init(T_L1_PNN._SwiftTLASystem.self, "T_L1_PNN"),
        .init(T_L1_PNS._SwiftTLASystem.self, "T_L1_PNS"),
        .init(T_L1_PON._SwiftTLASystem.self, "T_L1_PON"),
        .init(T_L1_PLN._SwiftTLASystem.self, "T_L1_PLN"),
        .init(T_L1_PLS._SwiftTLASystem.self, "T_L1_PLS"),
        .init(T_L1_NOS._SwiftTLASystem.self, "T_L1_NOS"),
        .init(T_L1_POS._SwiftTLASystem.self, "T_L1_POS"),
        .init(T_L1_POA._SwiftTLASystem.self, "T_L1_POA"),
        .init(T_L1_PNA._SwiftTLASystem.self, "T_L1_PNA"),
        .init(T_L1_PLA._SwiftTLASystem.self, "T_L1_PLA"),
        // Holders of linked copies of a model without members, and linked models holding such a holder. Not yet:
        // nothing.
        .init(T_LC_NNN._SwiftTLASystem.self, "T_LC_NNN", copies: ["ms": 2]),
        .init(T_LC_PNN._SwiftTLASystem.self, "T_LC_PNN", copies: ["ms": 2]),
        .init(T_LC_NNS._SwiftTLASystem.self, "T_LC_NNS", copies: ["ms": 2]),
        .init(T_LC_PNS._SwiftTLASystem.self, "T_LC_PNS", copies: ["ms": 2]),
        .init(T_LC_PNA._SwiftTLASystem.self, "T_LC_PNA", copies: ["ms": 2]),
        .init(WL_LC_NNN._SwiftTLASystem.self, "WL_LC_NNN", copies: ["p.ms": 2]),
        .init(WL_LC_PNN._SwiftTLASystem.self, "WL_LC_PNN", copies: ["p.ms": 2]),
        .init(WL_LC_NNS._SwiftTLASystem.self, "WL_LC_NNS", copies: ["p.ms": 2]),
        .init(WL_LC_PNS._SwiftTLASystem.self, "WL_LC_PNS", copies: ["p.ms": 2]),
        .init(WL_LC_PNA._SwiftTLASystem.self, "WL_LC_PNA", copies: ["p.ms": 2]),
    ]

    @Test("The composer over the generated conformance gives TLC's graph", arguments: shapes)
    func composedGraphIsTLCs(_ shape: OwnedShape) throws {
        let (found, fallbacks) = try _OwnedHoldingFallbacks.count { try shape.graph() }
        if shape.inPlace { #expect(fallbacks == 0, "\(shape.name) took \(fallbacks) steps on the system machine") }
        if shape.counts != nil || shape.like != nil {
            #expect(try ShapeFiles.golden(shape.name) == nil, "TLC has a graph of \(shape.name) now: compare with it")
            #expect(shape.counts.map { found.states.count == $0.states && found.edgeCount == $0.edges } ?? false, """
                \(shape.name): Swift \(found.states.count) states, \(found.edgeCount) edges; by hand \
                \(shape.counts.map { "\($0.states) states, \($0.edges) edges" } ?? "not counted")
                """)
            if let like = shape.like {
                let other = try #require(Self.shapes.first { $0.name == like }).graph()
                let stripped = Self.withoutBell(found, model: "M_" + shape.name.suffix(3), as: "M_" + like.suffix(3))
                #expect(stripped.isIsomorphic(to: other), """
                    \(shape.name): Swift \(stripped.states.count) states, \(stripped.edgeCount) edges; \
                    \(like) \(other.states.count) states, \(other.edgeCount) edges
                    """)
            }
            return
        }
        if let sibling = shape.sibling {
            #expect(try ShapeFiles.golden(shape.name) == nil, "TLC has a graph of \(shape.name) now: compare with it")
            let expected = try #require(try ShapeFiles.golden(sibling).map(ShapeGraph.init(held:)))
            let stripped = Self.withoutBell(found, model: "M_" + shape.name.suffix(3), as: "M_" + sibling.suffix(3))
            #expect(stripped.isIsomorphic(to: expected), """
                \(shape.name): Swift \(stripped.states.count) states, \(stripped.edgeCount) edges; \
                TLC's \(sibling) \(expected.states.count) states, \(expected.edgeCount) edges
                """)
            return
        }
        let expected = try #require(try ShapeFiles.golden(shape.name).map(ShapeGraph.init(held:)))
        #expect(found.isIsomorphic(to: expected), """
            \(shape.name): Swift \(found.states.count) states, \(found.edgeCount) edges; \
            TLC \(expected.states.count) states, \(expected.edgeCount) edges
            """)
    }
}

extension OneModelProtocolTests {
    /// `graph` without the fields of a copy's owned Bell, and of its handler, which a sibling's copies do not have. A
    /// copy's id names its model (`M_NON1`): the sibling's copies are of the sibling's model (`M_NNN1`).
    static func withoutBell(_ graph: ShapeGraph, model: String, as other: String) -> ShapeGraph {
        let bell = ["innerHeard=", "rang="]
        return ShapeGraph(states: graph.states.map { state in
            state.filter { field in !bell.contains { prefix in field.hasPrefix(prefix) } }
                .map { $0.replacingOccurrences(of: model, with: other) }.sorted()
        }, starts: graph.starts, edges: graph.successors.enumerated().flatMap { from, to in to.map { (from, $0) } })
    }
}

struct OwnedShape: Sendable, CustomTestStringConvertible {
    let name: String
    /// Whether every step runs in place, with none on the system machine (`_OwnedHolding.step`).
    let inPlace: Bool
    let graph: @Sendable () throws -> ShapeGraph
    /// For a shape TLC has no graph of, the shape whose TLC graph it must have by hand, without its own extra fields.
    let sibling: String?
    /// For a shape TLC has no graph of, nor of a sibling: its states and edges, counted by hand.
    let counts: (states: Int, edges: Int)?
    /// For such a shape, the shape in `OneModelProtocolTests.shapes` whose composed graph it must have, without its own
    /// extra fields.
    let like: String?
    var testDescription: String { name }

    init<Spec: SystemSpecification>(_: Spec.Type, _ name: String, _ start: (@Sendable () -> Spec.Model)? = nil,
                                    copies: [String: Int] = [:], inPlace: Bool = false, sibling: String? = nil,
                                    counts: (states: Int, edges: Int)? = nil, like: String? = nil)
    where Spec.Model: _LinkedComposable, Spec.Model._Action == SystemMachine<Spec>.Action,
          Spec.Configuration == EmptyModelConfiguration {
        self.name = name
        self.inPlace = inPlace
        self.sibling = sibling
        self.counts = counts
        self.like = like
        graph = { try ComposedShape<Spec>.graph(start?(), copies: copies) }
    }
}

/// The composer's graph of one model holding members, composed from the generated
/// `_LinkedComposable` alone: each state observed as the composer writes it (`_linkedFormal`).
enum ComposedShape<Spec: SystemSpecification>
where Spec.Model: _LinkedComposable, Spec.Model._Action == SystemMachine<Spec>.Action,
      Spec.Configuration == EmptyModelConfiguration {
    static func graph(_ start: Spec.Model?, copies: [String: Int] = [:]) throws -> ShapeGraph {
        // The check's pool of ids for each dictionary of copies, as `initialMachines(copies:)` makes it. The model starts
        // from the author's struct: a holder of copies that hold members has no system machine to start from.
        var pools = MemberIDPools()
        for (path, count) in copies {
            for role in SystemMachine<Spec>._systemCopyRoles where role.role == path { pools.sizes[role.model] = count }
            pools.bounds[path] = count
        }
        let composition: LinkedComposition
        if let start {
            // The inputs at the start are every input there is: the shapes' actions take no arguments but a copy's id,
            // which ranges over the check's pool. Each is an own action, a candidate of the own part (box 0).
            let own = try SystemLinkReference.$enclosing.withValue(.init(supplied: [], pools: pools)) {
                try #require(try Spec.members[0].initial(EmptyModelConfiguration()).first)
            }
            let inputs = try MemberIDPools.$current.withValue(pools) {
                try Spec.passthroughs.compactMap(\.input).flatMap { try $0.candidates(own) }.map(Spec.Model._linkedInput)
            }
            composition = try #require(LinkedComposition(composing: start, inputs: inputs))
        } else {
            // A holder of single members starts from the system machine, which every input of it ranges over.
            let machine = try #require(try SystemMachine<Spec>.initialMachines(copies: copies).first)
            let inputs = try machine.withIDPools {
                try Spec.inputs(at: machine.snapshot.members, configuration: machine.snapshot.configuration).map(\.action)
            }
            composition = try #require(LinkedComposition(composing: try machine._systemModel(), inputs: inputs.map(Spec.Model._linkedInput)))
        }
        let explored = composition.explore()
        let states = explored.states.map { ShapeGraph.observe(composed: composition.formal($0)) }
        return ShapeGraph(states: states, starts: Set(explored.starts), edges: explored.edges.map { ($0.from, $0.to) })
    }
}

extension ShapeGraph {
    /// A state as the composer writes it: the author's fields at any depth and the length of each mailbox that holds a
    /// message.
    static func observe(composed record: TLARecord) -> [String] {
        var found: [String] = []
        func collect(_ value: TLAValue, named name: String) {
            // Linked copies are functions from each copy's id: its record, or its mailbox.
            if case .function(let values) = value, values.values.allSatisfy({ value in
                if case .record = value { true } else if case .tuple = value { true } else { false }
            }) {
                for inner in values.values { collect(inner, named: name) }
                return
            }
            if name.hasSuffix("_inbox") || name.hasSuffix("_outbox") {
                if case .tuple(let items) = value, !items.isEmpty { found.append("queue=\(items.count)") }
                return
            }
            if case .record(let inner) = value {
                for field in inner.fields { collect(field.value, named: field.name) }
            } else if case .function(let copies) = value, copies.values.contains(where: { if case .record = $0 { true } else { false } }) {
                // A dictionary of copies held whole: a function from each copy's id to the copy's record.
                for copy in copies.values { collect(copy, named: name) }
            } else if let field = authorFields.filter({ name.lowercased().hasSuffix($0.lowercased()) })
                .max(by: { $0.count < $1.count }) {
                // A field of copies is a function from each copy's id to the copy's value.
                if case .function(let values) = value {
                    for inner in values.values { found.append("\(field)=\(HeldValue(inner).canonical)") }
                } else {
                    found.append("\(field)=\(HeldValue(value).canonical)")
                }
            }
        }
        for field in record.fields { collect(field.value, named: field.name) }
        return found.sorted()
    }
}
