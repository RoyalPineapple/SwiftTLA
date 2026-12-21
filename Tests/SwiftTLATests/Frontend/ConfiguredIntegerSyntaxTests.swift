import Testing
@testable import SwiftTLA

struct ConfiguredIntegerSyntaxTests {
    private let wire = ConfiguredInt64(prefix: "__Syntax")

    @Test("Only configured operators and tagged words change inside a mathematical view")
    func configuredCalls() throws {
        let one = ConfiguredInt64.literal(1)
        let negative = ConfiguredInt64.literal(-2)
        let call = "\(wire.add)(\(one), \(wire.add)(\(negative), x))"
        let untouched = #"(* café (* __SyntaxAdd(x, y) *) *) "__SyntaxAdd(x,y)""#
        let input = "<<\(untouched), \(call), __SyntaxAddOther(x, y)>>"
        #expect(try wire.checkingView(input) == "<<\(untouched), (1 + (-2 + x)), __SyntaxAddOther(x, y)>>")
    }

    @Test("A binder comma is not a helper argument separator")
    func nestedBinder() throws {
        let operand = #"IF \E x, y \in S : x = y THEN 1 ELSE 0"#
        let expression = "\(wire.less)(\(operand), \(ConfiguredInt64.literal(4)))"
        #expect(try wire.checkingView(expression) == "(\(operand) < 4)")
    }

    @Test("A configured helper is a complete top-level declaration, including its final body")
    func exactHelper() throws {
        func module(_ definitions: String) -> String {
            "---- MODULE Model ----\n\(ConfiguredInt64.declaration)\n\(definitions)\nResult == TRUE\n====\n"
        }
        let definitions = try wire.definitions
        let view = try ConfiguredInt64.checkingModuleView(module(definitions))
        #expect(view == "---- MODULE Model ----\n\nResult == TRUE\n====\n")
        for changed in ["(*\n\(definitions)\n*)", definitions + " /\\ FALSE",
                        definitions + "\n" + definitions] {
            #expect(throws: CompilationDiagnostic.self) {
                try ConfiguredInt64.checkingModuleView(module(changed))
            }
        }
    }

    @Test("The checking decoder recognizes canonical products and rejects malformed products")
    func configuredRangeView() throws {
        let tagSet = "{\"\(ConfiguredInt64.tag)\"}"
        let singleProduct = #"((\#(tagSet) \X {0} \X {0} \X {0} \X (1..2)))"#
        #expect(try wire.checkingView(singleProduct) == "((1..2))")
        let acrossLimbs = #"((\#(tagSet) \X {0} \X {0} \X {0} \X (65534..65535)) \cup (\#(tagSet) \X {0} \X {0} \X {1} \X (0..1)))"#
        let source = """
            ---- MODULE Model ----
            \(ConfiguredInt64.declaration)
            EXTENDS Integers, Sequences
            \(try wire.definitions)
            Candidates == \(acrossLimbs)
            ====
            """
        let decoded = try ConfiguredInt64.checkingModuleView(source)
        #expect(decoded.contains("Candidates == ((65534..65535) \\cup (65536..65537))"))
        #expect(!decoded.contains(ConfiguredInt64.tag))

        for malformed in [
            "(\(tagSet) \\X {0} \\X {0} \\X {0} \\X (1..2) \\X {0})",
            "(\(tagSet) \\X {0} \\X {0} \\X (0..1) \\X (0..1))",
            "(\(tagSet) \\X {0} \\X {0} \\X {0} \\X (65535..65536))"
        ] {
            #expect(throws: CompilationDiagnostic.self) { try wire.checkingView(malformed) }
        }
    }

    @Test("Malformed or unbound helper uses and noncanonical limbs cannot enter the checking view")
    func rejectsInvalidWire() {
        let tag = "\"\(ConfiguredInt64.tag)\""
        for expression in [tag, wire.add, "\(wire.add)(x)", "\(wire.less)(x, y, z)",
                           "<<\(tag), 0, 0, 0, 65536>>", "<<\(tag), 0, 0, 1>>",
                           "<<\(tag), 0, 0, 0, 01>>", "<<\(tag), - 1, 0, 0, 0>>"] {
            #expect(throws: CompilationDiagnostic.self) { try wire.checkingView(expression) }
        }
    }
}
