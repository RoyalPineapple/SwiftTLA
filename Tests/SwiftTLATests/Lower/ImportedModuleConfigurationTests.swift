import SwiftTLACompilerSupport
import Testing
import SwiftTLAExport
import UpstreamParity
import SwiftSyntax
import SwiftTLAMacros
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct ImportedModuleConfigurationTests {
    @Test("rotation records use generated validated projections")
    func projectsRotationRecords() throws {
        let raw = TLAValue.record(TLARecord([
            .init("shift", .int(1)), .init("seq", .function([.int(0): .int(7)]))
        ]))
        let rotation = try #require(ZeroBasedSequenceOperators.Rotation<Int>(formalValue: raw))
        #expect(rotation.shift == 1)
        #expect(rotation.seq.tlaValue == .function([.int(0): .int(7)]))
        #expect(rotation.tlaValue == raw)
        #expect(ZeroBasedSequenceOperators.Rotation<Int>(formalValue: .record(TLARecord([
            .init("shift", .int(1)), .init("seq", .bool(false))
        ]))) == nil)
        #expect(ZeroBasedSequenceOperators.Rotation<Int>(formalValue: .record(TLARecord([
            .init("shift", .int(1))
        ]))) == nil)
    }

    @Test("typed export retains transitive formal module dependencies")
    func retainsTransitiveDependencies() throws {
        let checked = try checkedModel(source: """
            @TLAModel struct Leaf {
                private(set) var slot = 0
                @Action mutating func stay() {}
            }
            @TLAModel struct Middle {
                private(set) var value = 0
                @Action mutating func stay() {}
                @Refinement var toLeaf: Leaf { Leaf(slot: value) }
            }
            @TLAModel struct Root {
                private(set) var value = 0
                @Action mutating func stay() {}
                @Refinement var toMiddle: Middle { Middle(value: value) }
            }
            """, declaration: "Root")
        let bundle = try checked.exported().comparisonBundle(checking: [], checkDeadlock: false)
        #expect(Set(bundle.imports.map(\.name)) == ["Leaf", "Middle"])
        #expect(bundle.tla.contains("INSTANCE Middle WITH value <- value"))
        let dependency = try #require(bundle.imports.first { $0.name == "Middle" })
        #expect(dependency.tla.contains("INSTANCE Leaf WITH slot <- value"))
        try bundle.validateDeclaredClosure()
    }
}
