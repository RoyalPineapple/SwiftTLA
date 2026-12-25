@testable import SwiftTLA
import Testing

/// A model that holds owned members is one model of the one model protocol (`_LinkedModel`), which the macro writes
/// onto the author's struct. The link composer, which checks systems of such models, explores the struct's own turns
/// and inputs; its graph must be TLC's graph of the shape's export.
@Suite("A model holding owned members is a _LinkedModel whose composed graph is TLC's")
struct OneModelProtocolTests {
    /// Every shape whose models hold only owned members, none of which holds a link.
    static let shapes: [OwnedShape] = [
        .init(T_O1_NNN._SwiftTLASystem.self, "T_O1_NNN"), .init(T_O1_NON._SwiftTLASystem.self, "T_O1_NON"),
        .init(T_O1_PNN._SwiftTLASystem.self, "T_O1_PNN"), .init(WO_O1_NNN._SwiftTLASystem.self, "WO_O1_NNN"),
        .init(WO_O1_NON._SwiftTLASystem.self, "WO_O1_NON"), .init(WO_O1_PNN._SwiftTLASystem.self, "WO_O1_PNN"),
        // Holders of a dictionary of copies of a model without members, and models owning such a holder.
        .init(T_OC_NNN._SwiftTLASystem.self, "T_OC_NNN", copies: ["ms": 2], inPlace: true),
        .init(T_OC_PNN._SwiftTLASystem.self, "T_OC_PNN", copies: ["ms": 2], inPlace: true),
        .init(WO_OC_NNN._SwiftTLASystem.self, "WO_OC_NNN", copies: ["p.ms": 2], inPlace: true),
        .init(WO_OC_PNN._SwiftTLASystem.self, "WO_OC_PNN", copies: ["p.ms": 2], inPlace: true),
        // Holders of a dictionary of linked copies of a model without members, and models linking such a holder.
        .init(linked: T_LC_NNN._SwiftTLASystem.self, "T_LC_NNN", copies: ["ms": 2]),
        .init(linked: T_LC_NNS._SwiftTLASystem.self, "T_LC_NNS", copies: ["ms": 2]),
        .init(linked: T_LC_PNN._SwiftTLASystem.self, "T_LC_PNN", copies: ["ms": 2]),
        .init(linked: T_LC_PNS._SwiftTLASystem.self, "T_LC_PNS", copies: ["ms": 2]),
        .init(linked: WL_LC_NNN._SwiftTLASystem.self, "WL_LC_NNN", copies: ["p.ms": 2]),
        .init(linked: WL_LC_NNS._SwiftTLASystem.self, "WL_LC_NNS", copies: ["p.ms": 2]),
        .init(linked: WL_LC_PNN._SwiftTLASystem.self, "WL_LC_PNN", copies: ["p.ms": 2]),
        .init(linked: WL_LC_PNS._SwiftTLASystem.self, "WL_LC_PNS", copies: ["p.ms": 2]),
    ]

    @Test("The composer over the generated conformance gives TLC's graph", arguments: shapes)
    func composedGraphIsTLCs(_ shape: OwnedShape) throws {
        let expected = try #require(try ShapeFiles.golden(shape.name).map(ShapeGraph.init(held:)))
        let (found, fallbacks) = try _OwnedHoldingFallbacks.count { try shape.graph() }
        if shape.inPlace { #expect(fallbacks == 0, "\(shape.name) took \(fallbacks) steps on the system machine") }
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
    var testDescription: String { name }

    init<Spec: SystemSpecification>(_: Spec.Type, _ name: String, copies: [String: Int] = [:], inPlace: Bool = false)
    where Spec.Model: _LinkedComposable, Spec.Model._Input == SystemMachine<Spec>.Action,
          Spec.Configuration == EmptyModelConfiguration {
        self.name = name
        self.inPlace = inPlace
        graph = { try ComposedShape<Spec>.graph(copies: copies) }
    }
}

extension OwnedShape {
    /// A model that holds linked members: every step runs in place, on the author's struct.
    init<Spec: SystemSpecification>(linked _: Spec.Type, _ name: String, copies: [String: Int] = [:])
    where Spec.Model: _LinkedComposable, Spec.Model._Action == SystemMachine<Spec>.Action,
          Spec.Configuration == EmptyModelConfiguration {
        self.name = name
        inPlace = true
        graph = { try ComposedLinkedShape<Spec>.graph(copies: copies) }
    }
}

/// The composer's graph of a model that holds linked members, composed from the generated `_LinkedComposable` of it
/// and of every member it links.
enum ComposedLinkedShape<Spec: SystemSpecification>
where Spec.Model: _LinkedComposable, Spec.Model._Action == SystemMachine<Spec>.Action,
      Spec.Configuration == EmptyModelConfiguration {
    static func graph(copies: [String: Int] = [:]) throws -> ShapeGraph {
        let start = try #require(try SystemMachine<Spec>.initialMachines(copies: copies).first)
        let inputs = try start.withIDPools {
            try Spec.inputs(at: start.snapshot.members, configuration: start.snapshot.configuration).map(\.action)
        }
        let composition = try #require(LinkedComposition(composing: try start._systemModel(),
                                                         inputs: inputs.map(Spec.Model._linkedInput)))
        let explored = composition.explore()
        let states = explored.states.map { ShapeGraph.observe(composed: composition.formal($0)) }
        return ShapeGraph(states: states, starts: Set(explored.starts), edges: explored.edges.map { ($0.from, $0.to) })
    }
}

/// The composer's graph of one model holding owned members, with nothing linked, composed from the generated
/// `_LinkedComposable` alone: each state observed as the composer writes it (`_linkedFormal`).
enum ComposedShape<Spec: SystemSpecification>
where Spec.Model: _LinkedComposable, Spec.Model._Input == SystemMachine<Spec>.Action,
      Spec.Configuration == EmptyModelConfiguration {
    static func graph(copies: [String: Int] = [:]) throws -> ShapeGraph {
        let start = try #require(try SystemMachine<Spec>.initialMachines(copies: copies).first)
        // The inputs at the start are every input there is: the shapes' actions take no arguments but a copy's id,
        // which ranges over the check's pool.
        let inputs = try start.withIDPools {
            try Spec.inputs(at: start.snapshot.members, configuration: start.snapshot.configuration).map(\.action)
        }
        let composition = try #require(LinkedComposition(composing: try start._systemModel(), inputs: inputs))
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
            // Linked copies: each copy's record and mailboxes are a function of its id.
            if case .function(let values) = value,
               values.values.allSatisfy({ if case .record = $0 { true } else if case .tuple = $0 { true } else { false } }) {
                for inner in values.values { collect(inner, named: name) }
                return
            }
            if name.hasSuffix("_inbox") || name.hasSuffix("_outbox") {
                if case .tuple(let items) = value, !items.isEmpty { found.append("queue=\(items.count)") }
                return
            }
            if case .record(let inner) = value {
                for field in inner.fields { collect(field.value, named: field.name) }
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
