import SharedTypeFixtures
import Testing
import SwiftTLA
@testable import SwiftTLANativeCompiler

struct LibraryDeclarationTests {
    @Test("a linked authored function uses checked native arithmetic, including overflow")
    func linkedFunctionPreservesCheckedArithmetic() throws {
        let machines = try LibraryCounterModel.Machine.initialMachines()
        var normal = try #require(machines.first { $0.state.count == 0 })
        try normal.send(.advance)
        #expect(normal.state.count == 1)

        var overflowing = try #require(machines.first { $0.state.count == Int.max })
        let before = overflowing.snapshot
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])) {
            try overflowing.send(.advance)
        }
        #expect(overflowing.snapshot == before)
    }

    @Test("the imported library reaches just the definitions used by the typed call")
    func exportsOnlyReachedLibraryDefinitions() throws {
        let source = """
            @TLAModel enum LibraryCounter {
                struct State { var count: Int = 0 }
                enum Action: String, CaseIterable, Sendable { case advance }
                static var spec: TLASpec {
                    #spec(State.self, actions: Action.self) { state in
                        Do(Action.advance) { state.count.set(CounterLibrary.advance(state.count)) }
                    }
                }
            }
            """
        let linked = TLAStandardLibrary.linked + [CounterLibrary.self]
        let model = try CompiledModel(source: source, declarationNamed: "LibraryCounter", linked: linked)
        let bundle = try model.render().tlaBundle
        let library = try #require(bundle.imports.first { $0.name == "CounterLibrary" })
        #expect(library.tla.contains("plusOne("))
        #expect(library.tla.contains("advance("))
        #expect(!library.tla.contains("unused("))
        #expect(throws: (any Error).self) {
            _ = try CompiledModel(source: source, declarationNamed: "LibraryCounter")
        }
    }
}
