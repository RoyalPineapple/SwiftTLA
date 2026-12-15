import Testing
import TLAPlusParser
import TLAPlusSyntax
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct ConfigurationValueExportTests {
    @Test("An override target or module with a directive spelling does not consume the next invariant")
    func contextualOverrides() throws {
        let config = TLCConfiguration(declarations: [
            .replacement("Nat", module: "ZSequences", target: "INVARIANT"),
            .replacement("Bounded", module: "NEXT", target: "Bound"),
            .replacement("Internal", module: "ZSequences", target: "_Bound"),
            .replacement("Unqualified", module: nil, target: "Bound"),
            .actionConstraint("Allowed")
        ], checkDeadlock: true, invariants: ["Safe"], properties: [], symmetry: [])
        let output = try config.render(usesSymmetryReduction: false)
        #expect(output == """
        SPECIFICATION Spec
        CHECK_DEADLOCK TRUE
        CONSTANT Nat <- [ZSequences]INVARIANT
        CONSTANT Bounded <- [NEXT]Bound
        CONSTANT Internal <- [ZSequences] _Bound
        CONSTANT Unqualified <- Bound
        ACTION_CONSTRAINT Allowed
        INVARIANT Safe

        """)
        let parsed = Parser.parseConfigFile(source: output)
        #expect(!parsed.hasError)
        let bindings = parsed.directives.compactMap { $0.as(ConfigConstantsDirectiveSyntax.self) }.flatMap(\.bindings)
        #expect(bindings.map { $0.moduleScope?.module.text } == ["ZSequences", "NEXT", "ZSequences", nil])
        #expect(bindings.map(\.value.trimmedDescription) == ["INVARIANT", "Bound", "_Bound", "Bound"])
        #expect(parsed.directives.last?.trimmedDescription == "INVARIANT Safe")
    }

    @Test("Configuration names use CFG word rules and preserve directive boundaries")
    func configurationNames() throws {
        let config = TLCConfiguration(declarations: [
            .constant("BOOLEAN", .constant("NEXT")),
            .replacement("Limit", module: "NEXT", target: "INVARIANT"),
        ], checkDeadlock: false, invariants: ["Safe"], properties: [], symmetry: [])
        let output = try config.render(usesSymmetryReduction: false)
        #expect(output == """
        SPECIFICATION Spec
        CHECK_DEADLOCK FALSE
        CONSTANT BOOLEAN = NEXT
        CONSTANT Limit <- [NEXT]INVARIANT
        INVARIANT Safe

        """)
        let parsed = Parser.parseConfigFile(source: output)
        #expect(!parsed.hasError)
        #expect(parsed.directives.compactMap { $0.as(ConfigConstantsDirectiveSyntax.self) }.flatMap(\.bindings)
            .map(\.nameComponents.trimmedDescription) == ["BOOLEAN", "Limit"])
        #expect(parsed.directives.map { $0.firstToken(viewMode: .sourceAccurate)?.text }
            == ["SPECIFICATION", "CHECK_DEADLOCK", "CONSTANT", "CONSTANT", "INVARIANT"])

        // A TLA+ reserved word names no constant, so the parser rejects it as a replaced name.
        for declaration in [TLCDeclaration.constant("NEXT", .int(1)),
                            .replacement("MODULE", module: "NEXT", target: "INVARIANT")] {
            let invalid = TLCConfiguration(declarations: [declaration],
                checkDeadlock: false, invariants: [], properties: [], symmetry: [])
            #expect(throws: CompilationDiagnostic.self) {
                try invalid.render(usesSymmetryReduction: false)
            }
        }
    }

    @Test("directive spellings remain bare model values in equality and nested set positions")
    func contextualModelValueBindings() throws {
        let nested: TLAValue = .set([.set([.constant("NEXT"), .constant("k1")]), .set([.constant("VIEW")])])
        let config = TLCConfiguration(declarations: [
            .constant("Alias", .constant("NEXT")),
            .replacement("Nat", module: "ZSequences", target: "Bound"),
            .constant("Keys", nested),
            .actionConstraint("Allowed")
        ], checkDeadlock: true, invariants: ["Safe"], properties: [], symmetry: [])
        #expect(try config.render(usesSymmetryReduction: false) == """
        SPECIFICATION Spec
        CHECK_DEADLOCK TRUE
        CONSTANT Alias = NEXT
        CONSTANT Nat <- [ZSequences]Bound
        CONSTANT Keys = {{NEXT, k1}, {VIEW}}
        ACTION_CONSTRAINT Allowed
        INVARIANT Safe

        """)
    }

    @Test("contextual model values do not allow unpromoted composite configuration values")
    func contextualModelValueRequiresLiteralBinding() {
        let config = TLCConfiguration(declarations: [.constant("Mixed", .set([.constant("NEXT"), .tuple([.int(1)])]))],
            checkDeadlock: false, invariants: [], properties: [], symmetry: [])
        #expect(throws: (any Error).self) { try config.render(usesSymmetryReduction: false) }
    }

    @Test("TLC configuration literals retain their direct representation", arguments: [
        (TLAValue.int(0), "0"), (.int(1_000_000_000), "1000000000"), (.bool(true), "TRUE"),
        (.string("jug"), #""jug""#), (.constant("Jug"), "Jug"), (.set([.constant("Jug")]), "{Jug}"),
        (.set([.set([]), .set([.int(3), .int(5)])]), "{{3, 5}, {}}")])
    func preservesLiterals(_ input: (value: TLAValue, expression: String)) throws {
        let rendered = try render(input.value)
        #expect(rendered.tlaBundle.cfg.contains("CONSTANT Input = \(input.expression)\n"))
        #expect(!rendered.tlaBundle.tla.contains("__SwiftTLAParameter__0 =="))
    }

    @Test("a configuration-only encoded string opts into decoded TLC evidence")
    func encodedConfigurationString() throws {
        let bundle = try render(.string("é")).tlaBundle
        #expect(!bundle.tla.contains(FormalStringEncoding.declaration))
        #expect(bundle.cfg.contains(#""__SwiftTLA_UTF8_V1__C3A9""#))
        #expect(bundle.usesFormalStringEncoding)

        let unmarkedExternal = TLAModuleBundle.external(root: .init(
            name: bundle.root.name, tla: bundle.tla, cfg: bundle.cfg))
        #expect(!unmarkedExternal.usesFormalStringEncoding)
    }

    @Test("nonliteral configuration values use collision-free definitions in both exports", arguments: [
        (TLAValue.function([:]), #"[__tla_fn_0 \in {} |-> TRUE]"#),
        (.function([.string("small"): .int(3), .string("big"): .int(5)]),
         #"[__tla_fn_0 \in {"big", "small"} |-> CASE (__tla_fn_0 = "big") -> 5 [] (__tla_fn_0 = "small") -> 3]"#),
        (.tuple([.int(1), .int(2)]), "<<1, 2>>"), (.tuple([.constant("Jug")]), "<<JugAlias>>"),
        (.record(["count": .int(2)]), "[count |-> 2]"),
        (.record(["WF_z": .int(1)]), #"[__tla_fn_0 \in {"WF_z"} |-> 1]"#),
        (.record(["SF_z": .bool(true)]), #"[__tla_fn_0 \in {"SF_z"} |-> TRUE]"#),
        (.record(["_1": .constant("Jug")]), #"[__tla_fn_0 \in {"_1"} |-> JugAlias]"#),
        (.record(["field with space": .int(2)]), #"[__tla_fn_0 \in {"field with space"} |-> 2]"#),
        (.record(TLARecord([])), #"[__tla_fn_0 \in {} |-> TRUE]"#),
        (.record(["é": .int(2)]), #"[__tla_fn_0 \in {"__SwiftTLA_UTF8_V1__C3A9"} |-> 2]"#),
        (.record(["e\u{301}": .int(2)]), #"[__tla_fn_0 \in {"__SwiftTLA_UTF8_V1__65CC81"} |-> 2]"#),
        (.record(["Jug": .constant("Jug")]), "[Jug |-> JugAlias]"),
        (.function([.constant("Jug"): .constant("Jug")]), #"[__tla_fn_0 \in {JugAlias} |-> JugAlias]"#),
        (.set([.tuple([.constant("Jug")])]), "{<<JugAlias>>}"), (.int(-1), "-1"),
        (.int(1_000_000_001), "(1 * 1000000000 + 1)"),
        (.int(Int(Int32.max)), "(2 * 1000000000 + 147483647)"),
        (.set([.int(1_000_000_001)]), "{(1 * 1000000000 + 1)}"),
        (.set([.function([.int(1): .int(2)])]), #"{[__tla_fn_0 \in {1} |-> 2]}"#),
        (.string("line\nbreak"), #""line\nbreak""#), (.string("a\"b"), #""a\"b""#),
        (.string("__SwiftTLAParameter__0\""), #""__SwiftTLAParameter__0\"""#)])
    func substitutesCompositeValues(_ input: (value: TLAValue, expression: String)) throws {
        for closedConstant in [false, true] {
            let rendered = try render(input.value, closedConstant: closedConstant)
            let selected = try rendered.selectingChecks(ModelChecks<String>(properties: []),
                formalPropertyNames: [:], fairnessProfile: "Profile")
            let bundles = [rendered.tlaBundle, try rendered.plusCalBundle(), try selected.plusCalBundle()]
            for bundle in bundles {
                #expect(bundle.cfg.contains("CONSTANT Input <- __SwiftTLAParameter__0\n"))
                #expect(!bundle.cfg.contains("CONSTANT Input ="))
                #expect(bundle.tla.contains("__SwiftTLAParameter__0 == \(input.expression)\n===="))
                if input.expression.contains("__SwiftTLA_UTF8_V1__") {
                    #expect(bundle.usesFormalStringEncoding)
                }
            }
        }
    }

    private func render(_ value: TLAValue, closedConstant: Bool = false) throws -> RenderedSpecification {
        func source(parameter: String) -> TLAModuleSource {
            TLAModuleSource(name: "ConfigurationValue", extends: [], body: [
                "CONSTANTS Input, JugAlias", "\(parameter) == TRUE", "Spec == TRUE", "ProfileSpec == TRUE"])
        }
        return try RenderedSpecification(_generatedModule: source(parameter: "__SwiftTLAParameter0"),
            compilationIdentity: "configuration-value",
            declarations: [.constant("JugAlias", .constant("Jug"))] + (closedConstant ? [.constant("Input", value)] : []),
            _generatedConstants: closedConstant ? [ConstantDecl("Input", value)] : [], checkDeadlock: true,
            _generatedIntegerBitWidth: Int.bitWidth,
            _generatedIntrinsicInvariants: [],
            invariants: [], reachabilityProperties: [], properties: [], refinements: [], symmetry: [],
            actions: [], _generatedPlusCal: .success(source(parameter: "__SwiftTLAParameter0")),
            _generatedPlusCalProfiles: ["Profile": .success(source(parameter: "__SwiftTLAParameter_0"))],
            _generatedParameters: closedConstant ? [] : [(name: "Input", value: value)],
            _generatedFairnessProfileOperators: ["Profile": "ProfileSpec"])
    }
}
