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
    where Spec.Model: _LinkedModel, Spec.Model._Input == SystemMachine<Spec>.Action,
          Spec.Configuration == EmptyModelConfiguration {
        self.name = name
        graph = { try ComposedShape<Spec>.graph() }
    }
}

/// The composer's graph of one model holding owned members, with nothing linked.
enum ComposedShape<Spec: SystemSpecification>
where Spec.Model: _LinkedModel, Spec.Model._Input == SystemMachine<Spec>.Action,
      Spec.Configuration == EmptyModelConfiguration {
    static func graph() throws -> ShapeGraph {
        let start = try #require(try SystemMachine<Spec>.initialMachines(configuration: EmptyModelConfiguration()).first)
        // The shapes' actions take no arguments, so the inputs at the start are every input there is.
        let inputs = try Spec.inputs(at: start.snapshot.members, configuration: start.snapshot.configuration)
            .map { Input(action: $0.action) }
        let composition = LinkedComposition(Value(model: try start._systemModel()), inputs: inputs, ports: [.leaves])
        let explored = composition.explore()
        let states = try explored.states.map { state -> [String] in
            let value = try #require(state.values[0].base as? Value)
            let machine = try _OwnedHolding<Spec>.machine(value.model)
            return ShapeGraph.observe(swift: try machine.formalProjection(of: machine.snapshot))
        }
        return ShapeGraph(states: states, starts: Set(explored.starts),
                          edges: explored.edges.map { ($0.from, $0.to) })
    }

    /// The author's struct, compared by the state it holds: the struct itself is not `Hashable`.
    struct Value: _LinkedModel, Hashable, TLAValueConvertible {
        var model: Spec.Model
        typealias _Turn = Spec.Model._Turn
        typealias _Said = Spec.Model._Said

        func _turns<E: Error>(_ visit: (_Turn) throws(E) -> Void) throws(E) { try model._turns(visit) }
        static var _strong: Bool { Spec.Model._strong }
        static var _inputsWaitForIdle: Bool { Spec.Model._inputsWaitForIdle }
        static func _sends(_ turn: _Turn) -> LinkSlots { Spec.Model._sends(turn) }
        static func _sends(_ input: Input) -> LinkSlots { Spec.Model._sends(input.action) }
        static func _port(_ said: _Said) -> Int { Spec.Model._port(said) }
        var _said: [_Said] {
            get { model._said }
            set { model._said = newValue }
        }
        mutating func _take(_ turn: _Turn) -> Bool { model._take(turn) }
        mutating func _apply(_ input: Input) -> Bool { model._apply(input.action) }

        private var snapshot: SystemSnapshot? { try? _OwnedHolding<Spec>.machine(model).snapshot }
        static func == (lhs: Self, rhs: Self) -> Bool { lhs.snapshot == rhs.snapshot }
        func hash(into hasher: inout Hasher) { hasher.combine(snapshot) }
        var tlaValue: TLAValue { .string("\(String(describing: snapshot))") }
        var sourceIssue: SourceModelIssue? { nil }
    }

    struct Input: Hashable, TLAValueConvertible {
        let action: SystemMachine<Spec>.Action
        var tlaValue: TLAValue { .string("\(action)") }
        var sourceIssue: SourceModelIssue? { nil }
    }
}
