import Foundation
import Testing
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
        #expect(declarations.syntaxTextBytes.elementsEqual(Self.baseline.utf8))
        #expect(try wire.definitions.utf8.elementsEqual(Self.baseline.utf8))
        guard case .local(let mathLocal) = declarations[0], case .instance(let math) = mathLocal.declaration,
              case .local(let seqLocal) = declarations[1], case .instance(let sequences) = seqLocal.declaration,
              case .local(let addLocal) = declarations[2], case .definition(let add) = addLocal.declaration,
              case .local(let rangeLocal) = declarations[8], case .definition(let range) = rangeLocal.declaration else {
            Issue.record("Expected named LOCAL instances and LOCAL operator declarations")
            return
        }
        #expect(math.name.text == "__WireMath" && math.module.text == "Integers")
        #expect(sequences.name.text == "__WireSeq" && sequences.module.text == "Sequences")
        #expect(add.body.expressionKind == .letIn)
        let bindings = add.body.children(viewMode: .all).filter { $0.kind == .operatorDeclaration }
        #expect(bindings.compactMap { $0.tokens().first?.text } == ["__WireLow", "__WireSecond", "__WireFirst", "__WireHigh"])
        let tuple = try #require(add.body.operands.last)
        #expect(tuple.expressionKind == .tuple)
        #expect(tuple.operands.dropFirst(2).map { $0.operands.first?.trimmedDescription } ==
            ["__WireMath!%", "__WireMath!%", "__WireMath!%"])
        let check = try #require(range.body.operands.last)
        #expect(check.expressionKind == .junctionList(.and))
        #expect(check.operands.map(\.expressionKind) == [.infix(.equal), .infix(.and), .quantified])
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
