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
    ]

    @Test("The composer over the generated conformance gives TLC's graph", arguments: shapes)
    func composedGraphIsTLCs(_ shape: OwnedShape) throws {
        let expected = try #require(try ShapeFiles.golden(shape.name).map(ShapeGraph.init(held:)))
        let found = try shape.graph()
        #expect(found.isIsomorphic(to: expected), """
            \(shape.name): Swift \(found.states.count) states, \(found.edgeCount) edges; \
            TLC \(expected.states.count) states, \(expected.edgeCount) edges
            """)
    }
}

struct OwnedShape: Sendable, CustomTestStringConvertible {
    let name: String
    let graph: @Sendable () throws -> ShapeGraph
    var testDescription: String { name }

    init<Spec: SystemSpecification>(_: Spec.Type, _ name: String)
    where Spec.Model: _LinkedComposable, Spec.Model._Input == SystemMachine<Spec>.Action,
          Spec.Configuration == EmptyModelConfiguration {
        self.name = name
        graph = { try ComposedShape<Spec>.graph() }
    }
}

/// The composer's graph of one model holding owned members, with nothing linked, composed from the generated
/// `_LinkedComposable` alone: each state observed as the composer writes it (`_linkedFormal`).
enum ComposedShape<Spec: SystemSpecification>
where Spec.Model: _LinkedComposable, Spec.Model._Input == SystemMachine<Spec>.Action,
      Spec.Configuration == EmptyModelConfiguration {
    static func graph() throws -> ShapeGraph {
        let start = try #require(try SystemMachine<Spec>.initialMachines(configuration: EmptyModelConfiguration()).first)
        // The shapes' actions take no arguments, so the inputs at the start are every input there is.
        let inputs = try Spec.inputs(at: start.snapshot.members, configuration: start.snapshot.configuration).map(\.action)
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
            if name.hasSuffix("_inbox") || name.hasSuffix("_outbox") {
                if case .tuple(let items) = value, !items.isEmpty { found.append("queue=\(items.count)") }
                return
            }
            if case .record(let inner) = value {
                for field in inner.fields { collect(field.value, named: field.name) }
            } else if let field = authorFields.filter({ name.lowercased().hasSuffix($0.lowercased()) })
                .max(by: { $0.count < $1.count }) {
                found.append("\(field)=\(HeldValue(value).canonical)")
            }
        }
        for field in record.fields { collect(field.value, named: field.name) }
        return found.sorted()
    }
}
