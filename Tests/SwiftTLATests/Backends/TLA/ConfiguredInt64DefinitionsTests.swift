import Foundation
import Testing
import TLAPlusSyntax
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct ConfiguredInt64DefinitionsTests {
    // Frozen spelling from the previous formal helper writer.
    private static let baseline = #"""
    LOCAL __WireMath == INSTANCE Integers
    LOCAL __WireSeq == INSTANCE Sequences
    LOCAL __WireAdd(__WireA, __WireB) ==
        LET __WireLow == __WireMath!+(__WireA[5], __WireB[5])
            __WireSecond == __WireMath!+(__WireMath!+(__WireA[4], __WireB[4]), __WireMath!\div(__WireLow, 65536))
            __WireFirst == __WireMath!+(__WireMath!+(__WireA[3], __WireB[3]), __WireMath!\div(__WireSecond, 65536))
            __WireHigh == __WireMath!+(__WireMath!+(__WireA[2], __WireB[2]), __WireMath!\div(__WireFirst, 65536))
        IN <<"__SwiftTLA_UTF8_V1__INT64", __WireHigh, __WireMath!%(__WireFirst, 65536), __WireMath!%(__WireSecond, 65536), __WireMath!%(__WireLow, 65536)>>
    LOCAL __WireCanAdd(__WireA, __WireB) ==
        LET __WireHigh == __WireAdd(__WireA, __WireB)[2]
        IN __WireMath!<=(-32768, __WireHigh) /\ __WireMath!<=(__WireHigh, 32767)
    LOCAL __WireLess(__WireA, __WireB) ==
        IF __WireA[2] # __WireB[2] THEN __WireMath!<(__WireA[2], __WireB[2])
        ELSE IF __WireA[3] # __WireB[3] THEN __WireMath!<(__WireA[3], __WireB[3])
        ELSE IF __WireA[4] # __WireB[4] THEN __WireMath!<(__WireA[4], __WireB[4])
        ELSE __WireMath!<(__WireA[5], __WireB[5])
    LOCAL __WireLessEqual(__WireA, __WireB) == ~__WireLess(__WireB, __WireA)
    LOCAL __WireGreater(__WireA, __WireB) == __WireLess(__WireB, __WireA)
    LOCAL __WireGreaterEqual(__WireA, __WireB) == ~__WireLess(__WireA, __WireB)
    LOCAL __WireInRange(__WireA) ==
        IF __WireSeq!Len(__WireA) # 5 THEN FALSE
        ELSE /\ __WireA[1] = "__SwiftTLA_UTF8_V1__INT64"
             /\ __WireMath!<=(-32768, __WireA[2]) /\ __WireMath!<=(__WireA[2], 32767)
             /\ \A __WireLow \in __WireMath!..(3, 5) :
                   __WireMath!<=(0, __WireA[__WireLow]) /\ __WireMath!<=(__WireA[__WireLow], 65535)
    """#

    @Test("The helper declaration list keeps exact bytes and typed carry and range operands")
    func helperSyntaxMatchesOriginalWriter() throws {
        let wire = ConfiguredInt64(prefix: "__Wire")
        let declarations = try wire.definitionSyntax()
        try #require(declarations.count == 9)
        #expect(try wire.definitions.utf8.elementsEqual(Self.baseline.utf8))
        guard let math = declarations[0].as(ModuleDefinitionDeclSyntax.self),
              let sequences = declarations[1].as(ModuleDefinitionDeclSyntax.self),
              let add = declarations[2].as(OperatorDeclSyntax.self),
              let range = declarations[8].as(OperatorDeclSyntax.self),
              declarations.allSatisfy(\.isLocal) else {
            Issue.record("Expected named LOCAL instances and LOCAL operator declarations")
            return
        }
        #expect(math.signature.name.text == "__WireMath" && math.instantiation.moduleName.text == "Integers")
        #expect(sequences.signature.name.text == "__WireSeq" && sequences.instantiation.moduleName.text == "Sequences")
        let body = try #require(add.body.as(LetExprSyntax.self))
        #expect(body.definitions.compactMap { $0.as(OperatorDeclSyntax.self)?.definedName }
            == ["__WireLow", "__WireSecond", "__WireFirst", "__WireHigh"])
        let tuple = try #require(body.body.as(TupleExprSyntax.self))
        #expect(tuple.elements.dropFirst(2).map { $0.expression.as(OperatorApplicationExprSyntax.self)?.callee.trimmedDescription } ==
            ["__WireMath!%", "__WireMath!%", "__WireMath!%"])
        let check = try #require(range.body.as(IfExprSyntax.self)?.elseBody.as(ConjunctionExprSyntax.self))
        let items = check.items.map(\.expression)
        #expect(items.count == 3 && items[0].operatorText == "=" && items[1].operatorText == "/\\")
        #expect(items[2].is(BoundQuantifierExprSyntax.self))
    }

    @Test("The checking reader accepts the original helper block and rejects a changed carry radix")
    func checkingReaderBindsHelperBytes() throws {
        let source = """
            ---- MODULE Original ----
            \(ConfiguredInt64.declaration)
            EXTENDS Integers, Sequences
            \(Self.baseline)
            Ready == TRUE
            ====
            """
        let checked = try ConfiguredInt64.checkingModuleComponents(source)
        #expect(checked.wire?.prefix == "__Wire")
        #expect(checked.view.contains("Ready == TRUE"))
        #expect(!checked.view.contains("__WireMath"))
        let changed = source.replacingOccurrences(of: #"__WireMath!\div(__WireLow, 65536)"#,
            with: #"__WireMath!\div(__WireLow, 65535)"#)
        try #require(changed != source)
        #expect(throws: CompilationDiagnostic.self) {
            try ConfiguredInt64.checkingModuleComponents(changed)
        }
    }
}
