import Foundation
@testable import SwiftTLA
import Testing

/// A model that holds owned members is one model of the one model protocol (`_LinkedModel`), which the macro writes
/// onto the author's struct. The link composer, which checks systems of such models, explores the struct's own turns
/// and inputs; its graph must be TLC's graph of the shape's export.
@Suite("A model holding owned members is a _LinkedModel whose composed graph is TLC's")
struct OneModelProtocolTests {
    /// Every shape whose models hold only owned members, none of which holds a link.
    static let shapes: [OwnedShape] = [
        .init(T_O1_NNN._SwiftTLASystem.self, "T_O1_NNN", T_O1_NNN()), .init(T_O1_NON._SwiftTLASystem.self, "T_O1_NON", T_O1_NON()),
        .init(T_O1_PNN._SwiftTLASystem.self, "T_O1_PNN", T_O1_PNN()), .init(WO_O1_NNN._SwiftTLASystem.self, "WO_O1_NNN", WO_O1_NNN()),
        .init(WO_O1_NON._SwiftTLASystem.self, "WO_O1_NON", WO_O1_NON()), .init(WO_O1_PNN._SwiftTLASystem.self, "WO_O1_PNN", WO_O1_PNN()),
        // Holders of a dictionary of copies of a model without members, and models owning such a holder.
        .init(T_OC_NNN._SwiftTLASystem.self, "T_OC_NNN", T_OC_NNN(), copies: ["ms": 2], inPlace: true),
        .init(T_OC_PNN._SwiftTLASystem.self, "T_OC_PNN", T_OC_PNN(), copies: ["ms": 2], inPlace: true),
        .init(WO_OC_NNN._SwiftTLASystem.self, "WO_OC_NNN", WO_OC_NNN(), copies: ["p.ms": 2], inPlace: true),
        .init(WO_OC_PNN._SwiftTLASystem.self, "WO_OC_PNN", WO_OC_PNN(), copies: ["p.ms": 2], inPlace: true),
        // A holder of such copies held on a link: each step waits for room for what it says to its holder.
        .init(WL_OC_NNN._SwiftTLASystem.self, "WL_OC_NNN", WL_OC_NNN(), copies: ["p.ms": 2], inPlace: true),
        .init(WL_OC_PNN._SwiftTLASystem.self, "WL_OC_PNN", WL_OC_PNN(), copies: ["p.ms": 2], inPlace: true),
        // Copies that hold an owned member of their own. The gate refuses their export (copies that hold members), so
        // TLC has no graph of them. Each copy's owned Bell rings inside the copy's own action, so by hand each graph is
        // TLC's graph of the same shape with copies without members, once the Bell's fields are left out
        // (`OwnedShape.sibling`).
        .init(T_OC_NON._SwiftTLASystem.self, "T_OC_NON", T_OC_NON(), copies: ["ms": 2], inPlace: true, sibling: "T_OC_NNN"),
        .init(T_OC_PON._SwiftTLASystem.self, "T_OC_PON", T_OC_PON(), copies: ["ms": 2], inPlace: true, sibling: "T_OC_PNN"),
        .init(WO_OC_NON._SwiftTLASystem.self, "WO_OC_NON", WO_OC_NON(), copies: ["p.ms": 2], inPlace: true, sibling: "WO_OC_NNN"),
        .init(WO_OC_PON._SwiftTLASystem.self, "WO_OC_PON", WO_OC_PON(), copies: ["p.ms": 2], inPlace: true, sibling: "WO_OC_PNN"),
        .init(WL_OC_NON._SwiftTLASystem.self, "WL_OC_NON", WL_OC_NON(), copies: ["p.ms": 2], inPlace: true, sibling: "WL_OC_NNN"),
        .init(WL_OC_PON._SwiftTLASystem.self, "WL_OC_PON", WL_OC_PON(), copies: ["p.ms": 2], inPlace: true, sibling: "WL_OC_PNN"),
    ]

    @Test("The composer over the generated conformance gives TLC's graph", arguments: shapes)
    func composedGraphIsTLCs(_ shape: OwnedShape) throws {
        let (found, fallbacks) = try _OwnedHoldingFallbacks.count { try shape.graph() }
        if shape.inPlace { #expect(fallbacks == 0, "\(shape.name) took \(fallbacks) steps on the system machine") }
        if let sibling = shape.sibling {
            #expect(try ShapeFiles.golden(shape.name) == nil, "TLC has a graph of \(shape.name) now: compare with it")
            let expected = try #require(try ShapeFiles.golden(sibling).map(ShapeGraph.init(held:)))
            // The fields of the copy's owned Bell, and of its handler, which the sibling's copies do not have.
            // A copy's id names its model (`M_NON1`): the sibling's copies are of the sibling's model (`M_NNN1`).
            let bell = ["innerHeard=", "rang="]
            let (model, other) = ("M_" + shape.name.suffix(3), "M_" + sibling.suffix(3))
            let stripped = ShapeGraph(states: found.states.map { state in
                state.filter { field in !bell.contains { prefix in field.hasPrefix(prefix) } }
                    .map { $0.replacingOccurrences(of: model, with: other) }.sorted()
            },
                                      starts: found.starts, edges: found.successors.enumerated().flatMap { from, to in to.map { (from, $0) } })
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

struct OwnedShape: Sendable, CustomTestStringConvertible {
    let name: String
    /// Whether every step runs in place, with none on the system machine (`_OwnedHolding.step`).
    let inPlace: Bool
    let graph: @Sendable () throws -> ShapeGraph
    /// For a shape TLC has no graph of, the shape whose TLC graph it must have by hand, without its own extra fields.
    let sibling: String?
    var testDescription: String { name }

    init<Spec: SystemSpecification>(_: Spec.Type, _ name: String, _ start: @autoclosure @escaping @Sendable () -> Spec.Model,
                                    copies: [String: Int] = [:], inPlace: Bool = false, sibling: String? = nil)
    where Spec.Model: _LinkedComposable, Spec.Model._Action == SystemMachine<Spec>.Action,
          Spec.Configuration == EmptyModelConfiguration {
        self.name = name
        self.inPlace = inPlace
        self.sibling = sibling
        graph = { try ComposedShape<Spec>.graph(start(), copies: copies) }
    }
}

/// The composer's graph of one model holding owned members, with nothing linked, composed from the generated
/// `_LinkedComposable` alone: each state observed as the composer writes it (`_linkedFormal`).
enum ComposedShape<Spec: SystemSpecification>
where Spec.Model: _LinkedComposable, Spec.Model._Action == SystemMachine<Spec>.Action,
      Spec.Configuration == EmptyModelConfiguration {
    static func graph(_ start: Spec.Model, copies: [String: Int] = [:]) throws -> ShapeGraph {
        // The check's pool of ids for each dictionary of copies, as `initialMachines(copies:)` makes it. The model starts
        // from the author's struct: a holder of copies that hold members has no system machine to start from.
        var pools = MemberIDPools()
        for (path, count) in copies {
            for role in SystemMachine<Spec>._systemCopyRoles where role.role == path { pools.sizes[role.model] = count }
            pools.bounds[path] = count
        }
        // The inputs at the start are every input there is: the shapes' actions take no arguments but a copy's id,
        // which ranges over the check's pool. Each is an own action, a candidate of the own part (box 0).
        let own = try SystemLinkReference.$enclosing.withValue(.init(supplied: [], pools: pools)) {
            try #require(try Spec.members[0].initial(EmptyModelConfiguration()).first)
        }
        let inputs = try MemberIDPools.$current.withValue(pools) {
            try Spec.passthroughs.compactMap(\.input).flatMap { try $0.candidates(own) }.map(Spec.Model._linkedInput)
        }
        let composition = try #require(LinkedComposition(composing: start, inputs: inputs))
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
