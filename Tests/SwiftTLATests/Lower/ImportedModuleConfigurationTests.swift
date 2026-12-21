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
    @Test("sets retain contextual empty functions without admitting nonempty tuples")
    func contextualFunctionSets() throws {
        for empty in [true, false] {
            let candidate = StateExpr.functionLiteral(.integerRange(0, 1), "key", 0)
            for tuple in [StateExpr.tupleLiteral(empty ? [] : [.int(1)]),
                          StateExpr.value(.tuple(empty ? [] : [.int(1)]))] {
                let domain = StateExpr.ifThenElse(.bool(true), .setLiteral([tuple]), .setLiteral([candidate]))
                let result = Var<Bool>("result")
                let spec = TLASpec("ContextualFunctionSets") {
                    Variable(result, Expr<Bool>(.in(candidate, domain)))
                }
                let compilation = try spec.compile()
                if empty {
                    _ = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
                } else {
                    #expect(throws: CompilationDiagnostic.self) {
                        try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
                    }
                }
            }
        }
    }

    @Test("rotation records use generated validated projections")
    func projectsRotationRecords() throws {
        let raw = TLAValue.record(TLARecord([
            .init("shift", .int(1)), .init("seq", .function([.int(0): .int(7)]))
        ]))
        let rotation = try #require(ZSequences.Rotation<Int>(formalValue: raw))
        #expect(rotation.shift == 1)
        #expect(rotation.seq.tlaValue == .function([.int(0): .int(7)]))
        #expect(rotation.tlaValue == raw)
        #expect(ZSequences.Rotation<Int>(formalValue: .record(TLARecord([
            .init("shift", .int(1)), .init("seq", .bool(false))
        ]))) == nil)
        #expect(ZSequences.Rotation<Int>(formalValue: .record(TLARecord([
            .init("shift", .int(1))
        ]))) == nil)
    }

    @Test("imported sequence calls retain lexical bindings and reject malformed arguments")
    func parsesScopedSequenceCalls() throws {
        let parser = ParserSession(allowsUnboundValueNames: false)
        let scope = ParserSession.TypedFacadeScope.empty.extending(binding: "input",
            to: .variable("resolvedInput"), shape: .dictionary(.int, .int))
        #expect(parser.decodeTypedFacadeValue(ExprSyntax(stringLiteral:
            "SwiftTLA.ZSequences.rotation(of: input, leftBy: 1)"), scope: scope) ==
            .recursiveCall("Rotation", [.variable("resolvedInput"), .int(1)]))
        #expect(parser.decodeTypedFacadeValue(ExprSyntax(stringLiteral:
            "ZSequences.zeroBased(from: input)"), scope: scope) ==
            .recursiveCall("ZSeqFromSeq", [.variable("resolvedInput")]))
        #expect(parser.decodeTypedFacadeValue(ExprSyntax(stringLiteral:
            "ZSequences.oneBased(from: input)"), scope: scope) ==
            ZSequences.oneBasedExpression(from: .variable("resolvedInput")))
        for source in ["ZSequences.rotation(of: input)",
                       "ZSequences.rotation(of: input, leftBy: 1, extra: 2)",
                       "ZSequences.sequences(of: input)",
                       "ZSequences.zeroBased(of: input)",
                       "ZSequences.oneBased(from: input, extra: 1)",
                       "ZSequences.length(of: missing)"] {
            #expect(parser.decodeTypedFacadeValue(ExprSyntax(stringLiteral: source), scope: scope) == nil)
        }
    }

    @Test("sequence conversions retain explicitly declared element types even for empty inputs")
    func conversionResultTypes() {
        let parser = ParserSession()
        let scope = ParserSession.TypedFacadeScope.empty
            .extending(binding: "array", to: .variable("array"), shape: .array(.named("Member")))
            .extending(binding: "zero", to: .variable("zero"), shape: .dictionary(.int, .named("Member")))
        #expect(parser.typedFacadeValueType("ZSequences.zeroBased(from: array)", scope: scope)
            == .dictionary(.int, .named("Member")))
        #expect(parser.typedFacadeValueType("ZSequences.oneBased(from: zero)", scope: scope)
            == .array(.named("Member")))
        #expect(parser.typedFacadeValueType("ZSequences.zeroBased(from: Array<Int>([]))", scope: scope)
            == .dictionary(.int, .int))
        #expect(parser.typedFacadeValueType(
            "ZSequences.oneBased(from: ZSequences.zeroBased(from: Array<Int>([])))", scope: scope) == .array(.int))
        #expect(parser.typedFacadeValueType("ZSequences.zeroBased(from: missing)", scope: scope) == nil)
        #expect(parser.typedFacadeValueType("ZSequences.oneBased(from: array)", scope: scope) == nil)
    }

    @Test("only an empty formal tuple admits a contextual function representation")
    func contextualEmptyFunctions() throws {
        let target = Var<ZeroBasedSequence<Int>>("target")
        for expression in [StateExpr.tupleLiteral([]), StateExpr.value(.tuple([])),
                           StateExpr.tupleLiteral([.int(1)]), StateExpr.value(.tuple([.int(1)]))] {
            let specification = TLASpec("ContextualFunction") {
                Variable(target, Expr<ZeroBasedSequence<Int>>(expression))
            }
            let compilation = try specification.compile()
            if expression == .tupleLiteral([]) || expression == .value(.tuple([])) {
                _ = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
                let model = try checkedModel(source: """
                    @TLAModel struct ContextualFunction { private(set) var target: [Int: Int] = [:] }
                    """, declaration: "ContextualFunction")
                #expect(try model.exported().tla.contains("Init == target = <<>>"))
            } else {
                #expect(throws: CompilationDiagnostic.self) {
                    try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
                }
            }
        }
    }

    @Test("typed export retains transitive formal module dependencies")
    func retainsTransitiveDependencies() throws {
        let leaf = TLASpec("Leaf") {
            DefineRecursive("Identity", params: ["argument"]) { .variable("argument") }
        }
        let middle = TLASpec("Middle") { Import(leaf) }
        let value = Var<Int>("value", 0)
        let root = TLASpec("Root") {
            Import(middle)
            Variable(value)
            Action("stay") { value.stays }
        }
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: root.compile()))
        #expect(Set(program.moduleImports.modules.map(\.metadata.name)) == ["Leaf", "Middle"])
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
