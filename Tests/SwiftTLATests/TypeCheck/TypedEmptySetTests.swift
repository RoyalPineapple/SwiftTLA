import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct TypedEmptySetTests {
    private static let declaration = "EmptySetCaller"

    private static func source(integerArgument: String = "Set<Int>()") -> String {
        """
        @TLAModel enum \(declaration) {
            struct State { var count: Int = 0 }
            enum Action: String, CaseIterable, Sendable { case integers, flags }

            static func size<Element: Hashable>(_ members: Set<Element>) -> Int { members.count }

            static var spec: TLASpec {
                #spec(State.self, actions: Action.self) { state in
                    Do(Action.integers) { state.count.set(size(\(integerArgument))) }
                    Do(Action.flags) { state.count.set(size(Swift.Set<Bool>())) }
                }
            }
        }
        """
    }

    @Test("An empty Set constructor retains its concrete element type in each specialization")
    func preservesExplicitElementType() throws {
        let model = try CompiledModel(fixtureSource: Self.source(), declarationNamed: Self.declaration)
        let parameterTypes = Set(model.program.functions.flatMap { $0.parameters.map(\.type) })
        #expect(parameterTypes == [.set(.int), .set(.bool)])
        #expect(try model.render().tlaBundle.root.tla.contains("Cardinality"))
    }

    @Test("An untyped empty Set argument supplies no element type")
    func requiresAnElementTypeForAnUnconstrainedSet() {
        #expect(throws: CompilationDiagnostic.self) {
            try CompiledModel(fixtureSource: Self.source(integerArgument: "Set()"), declarationNamed: Self.declaration)
        }
    }
}
