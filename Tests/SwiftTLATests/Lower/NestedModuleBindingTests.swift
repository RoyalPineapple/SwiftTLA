import SwiftTLA
import SwiftTLACompiler
import Testing

struct NestedModuleBindingTests {
    @Test func innerAndOuterCountKeepTheirOwnInitializersAndWrites() throws {
        let source = """
            @TLAModel
            struct Inner {
                var count = 2
                @Action("advance") mutating func advance() { count += 1 }
            }

            @TLAModel
            struct Outer {
                @TLADomain(IntRange(1, through: 2)) let increment: Int
                var count = 10
                @Action("advance") mutating func advance() { count += increment }
                @Refinement var target: Inner.State { .init(count: count - 8) }
            }
            """
        let inner = try CompiledModel(fixtureSource: source, declarationNamed: "Inner")
        let model = try CompiledModel(fixtureSource: source, declarationNamed: "Outer")
        let bundle = try model.render(configuration: projection([("increment", .int(1))]), linking: [inner]).tlaBundle
        try #require(bundle.imports.count == 1)
        let innerModule = try #require(bundle.imports.first)
        #expect(bundle.root.tla.contains("count = 10"))
        #expect(bundle.root.tla.contains("count + increment"))
        #expect(innerModule.tla.contains("count = 2"))
        #expect(innerModule.tla.contains("count + 1"))
        #expect(!innerModule.tla.contains("increment"))
    }
}
