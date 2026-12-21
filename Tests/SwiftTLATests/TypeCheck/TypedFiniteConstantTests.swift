import SwiftTLACompilerSupport
import SwiftTLAExport
import UpstreamParity
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
@testable import SwiftTLA
import Testing

struct TypedFiniteConstantTests {
    @Test(arguments: ["Value", "WF_Value", "SF_Value", "_1", "TRUE", "FALSE", "BOOLEAN", "STRING", "Len", "Int", "Nat",
                      "_", "Init", "Next", "Spec", "vars", "Cardinality", "IsFiniteSet"])
    func builderRetainsAndExportsAClosedTypedFiniteSet(_ name: String) throws {
        let sibling = ["WF_Value": "_WF_Value", "SF_Value": "_SF_Value", "_1": "v_1"][name] ?? "Sibling"
        var spec = TLASpec(name: "TypedFiniteConstant", variables: [NamedVar(name: "count",
            initialization: .expression(.cardinality(.variable(name))), generatedSwiftType: "Int", origin: .source)],
            actions: [], invariants: [])
        spec.constants = [ConstantDecl(name, .set([.int(1), .int(2)])), ConstantDecl(sibling, .set([.int(3)]))]
        let compilation = try spec.compile()
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        #expect(program.moduleName == "TypedFiniteConstant")

        let swift = name == "_" ? "`_`" : name
        let source = """
            @TLAModel struct TypedFiniteConstant {
                let \(swift): Set<Int>
                let \(sibling): Set<Int>
                private(set) var count = \(swift).count
                @Assumption var fixed: Bool { \(swift) == Set([1, 2]) }
                @Action mutating func stay() {}
            }
            """
        let module = try checkedModel(source: source, declaration: "TypedFiniteConstant",
            values: [swift: "Set([1, 2])", sibling: "Set([3])"]).exported()
        let bundle = try module.comparisonBundle(checking: [], checkDeadlock: false)
        let binding = try #require(bundle.cfg.split(separator: "\n").first {
            $0.hasPrefix("CONSTANT ") && $0.hasSuffix(" = {1, 2}")
        })
        let formalName = String(binding.dropFirst("CONSTANT ".count).prefix { !$0.isWhitespace })
        #expect(program.moduleMetadata.constants == [
            ConstantDecl(formalName, .set([.int(1), .int(2)])), ConstantDecl(sibling, .set([.int(3)]))
        ])
        #expect(formalName.utf8.contains { (65...90).contains($0) || (97...122).contains($0) })
        #expect(!formalName.hasPrefix("WF_") && !formalName.hasPrefix("SF_"))
        #expect(!["TRUE", "FALSE", "BOOLEAN", "STRING", "Len", "Int", "Nat"].contains(formalName))
        #expect(formalName != sibling)
        #expect(name == "Value" ? formalName == name : formalName != name)
        let declaration = try #require(bundle.tla.split(separator: "\n").first { $0.hasPrefix("CONSTANTS ") })
        let names = declaration.dropFirst("CONSTANTS ".count).split(separator: ",").map { String($0.filter { !$0.isWhitespace }) }
        #expect(names.count == 2 && names.contains(formalName) && names.contains(sibling))
        #expect(bundle.tla.contains("Init == count = Cardinality(\(formalName))"))
        #expect(bundle.tla.contains("fixed == \(formalName) = {1, 2}"))
        #expect(bundle.tla.contains("ASSUME fixed"))
        #expect(bundle.cfg.contains("CONSTANT \(sibling) = {3}"))
        let cfgLines = module.configuration.split(separator: "\n").map(String.init)
        #expect(cfgLines.contains("CONSTANT \(formalName) = {1, 2}"))
        #expect(module.tla.contains("fixed == \(formalName) = {1, 2}"))
        #expect(module.tla.contains("ASSUME fixed"))
    }
}
