import SwiftTLAGateCore
import SwiftTLAExport
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct TypedEmptySetTests {
    private static let declaration = "EmptySetCaller"

    private static func source(integerArgument: String = "Set<Int>()") -> String {
        """
        @TLAModel struct \(declaration) {
            private(set) var count: Int = 0

            static func size<Element: Hashable>(_ members: Set<Element>) -> Int { members.count }

            @Action mutating func integers() { count = Self.size(\(integerArgument)) }
            @Action mutating func flags() { count = Self.size(Swift.Set<Bool>()) }
        }
        """
    }

    @Test("An empty Set constructor retains its concrete element type in each specialization")
    func preservesExplicitElementType() throws {
        let model = try CompiledModel(fixtureSource: Self.source(), declarationNamed: Self.declaration)
        let parameterTypes = Set(model.program.functions.flatMap { $0.parameters.map(\.type) })
        #expect(parameterTypes == [.set(.int), .set(.bool)])
        let checked = try checkedModel(source: Self.source(), declaration: Self.declaration)
        #expect(Set(checked.helpers.flatMap { $0.parameters.map(\.type) }) == [.set(.int), .set(.bool)])
        #expect(try checked.exported().tla.contains("Cardinality"))
    }

    @Test("An untyped empty Set argument supplies no element type")
    func requiresAnElementTypeForAnUnconstrainedSet() {
        let refused = Gate.check(source: Self.source(integerArgument: "Set()"), file: "Untyped.swift")
        #expect(!refused.diagnostics.isEmpty)
        #expect(throws: CompilationDiagnostic.self) {
            try CompiledModel(fixtureSource: Self.source(integerArgument: "Set()"), declarationNamed: Self.declaration)
        }
    }
}
