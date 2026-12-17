import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct TypedEmptySetTests {
    private static let declaration = "EmptySetCaller"

    private static func source(integerArgument: String = "Set<Int>()") -> String {
        """
        @TLAModel struct \(declaration) {
            var count: Int = 0

            static func size<Element: Hashable>(_ members: Set<Element>) -> Int { members.count }

            @Action("integers") mutating func integers() { count = Self.size(\(integerArgument)) }
            @Action("flags") mutating func flags() { count = Self.size(Swift.Set<Bool>()) }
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
