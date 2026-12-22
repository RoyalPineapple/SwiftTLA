import SwiftTLA
import SwiftTLAExport
@testable import UpstreamParity
import Testing

struct NestedModuleBindingTests {
    @Test func innerAndOuterCountKeepTheirOwnInitializersAndWrites() throws {
        let source = """
            @TLAModel
            struct Inner {
                private(set) var count = 2
                @Action mutating func advance() { count += 1 }
            }

            @TLAModel
            struct Outer {
                let increment: Int
                private(set) var count = 10
                @Action mutating func advance() { count += increment }
                @Refinement var target: Inner { Inner(count: count - 8) }
            }
            """
        let checked = try checkedModel(source: source, declaration: "Outer")
        let module = try checked.configured(with: projection([("increment", .int(1))])).exported()
        try #require(module.imports.count == 1)
        let innerModule = try #require(module.imports.values.first)
        #expect(module.tla.contains("count = 10"))
        #expect(module.tla.contains("count' = count + increment"))
        #expect(module.tla.contains("INSTANCE Inner WITH count <- count - 8"))
        #expect(module.configuration.contains("increment = 1"))
        #expect(innerModule.tla.contains("count = 2"))
        #expect(innerModule.tla.contains("count + 1"))
        #expect(!innerModule.tla.contains("increment"))
    }
}
