import SwiftTLAExport
import Testing
import TLAPlusParser
import TLAPlusSyntax
@testable import SwiftTLA
@testable import UpstreamParity

struct ConfigurationValueExportTests {
    @Test("An external override target or module with a directive spelling does not consume the next invariant")
    func contextualOverrides() {
        let output = """
        SPECIFICATION Spec
        CHECK_DEADLOCK TRUE
        CONSTANT Nat <- [ZSequences]INVARIANT
        CONSTANT Bounded <- [NEXT]Bound
        CONSTANT Internal <- [ZSequences] _Bound
        CONSTANT Unqualified <- Bound
        ACTION_CONSTRAINT Allowed
        INVARIANT Safe

        """
        let parsed = Parser.parseConfigFile(source: output)
        #expect(!parsed.hasError)
        #expect(parsed.description == output)
        let bindings = parsed.directives.compactMap { $0.as(ConfigConstantsDirectiveSyntax.self) }.flatMap(\.bindings)
        #expect(bindings.map { $0.moduleScope?.module.text } == ["ZSequences", "NEXT", "ZSequences", nil])
        #expect(bindings.map(\.value.trimmedDescription) == ["INVARIANT", "Bound", "_Bound", "Bound"])
        #expect(parsed.directives.last?.trimmedDescription == "INVARIANT Safe")
    }

    @Test("Configuration names use CFG word rules and preserve directive boundaries")
    func configurationNames() {
        let output = """
        SPECIFICATION Spec
        CHECK_DEADLOCK FALSE
        CONSTANT BOOLEAN = NEXT
        CONSTANT Limit <- [NEXT]INVARIANT
        INVARIANT Safe

        """
        let parsed = Parser.parseConfigFile(source: output)
        #expect(!parsed.hasError)
        #expect(parsed.description == output)
        #expect(parsed.directives.compactMap { $0.as(ConfigConstantsDirectiveSyntax.self) }.flatMap(\.bindings)
            .map(\.nameComponents.trimmedDescription) == ["BOOLEAN", "Limit"])
        #expect(parsed.directives.map { $0.firstToken(viewMode: .sourceAccurate)?.text }
            == ["SPECIFICATION", "CHECK_DEADLOCK", "CONSTANT", "CONSTANT", "INVARIANT"])

        for line in ["CONSTANT NEXT = 1", "CONSTANT MODULE <- [NEXT]INVARIANT"] {
            let invalid = Parser.parseConfigFile(source: line)
            #expect(invalid.hasError || invalid.directives.count != 1)
        }
    }

    @Test("The names reserved in a CFG binding match the pinned parser’s directive grammar")
    func directiveGrammar() {
        var directives: Set<String> = []
        for raw in UInt8.min...UInt8.max {
            guard let keyword = TLAPlusSyntax.Keyword(rawValue: raw) else { continue }
            let name = TLAPlusSyntax.TokenSyntax.keyword(keyword).text
            if !Parser.parseConfigFile(source: name).directives.isEmpty { directives.insert(name) }
        }
        #expect(directives == tlcDirectiveNames)
    }

    private func directiveValues() throws -> ExportedModule {
        let model = try checkedModel(source: """
            enum Member: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
                case NEXT, VIEW, k1
                static let finiteValues = allCases
                var tlaValue: TLAValue { .constant(rawValue) }
                init?(formalValue: TLAValue) {
                    guard case .constant(let name) = formalValue else { return nil }
                    self.init(rawValue: name)
                }
            }
            @TLAModel struct DirectiveValues {
                let NEXT: Member
                let VIEW: Set<Set<Member>>
                private(set) var value = 0
                @Action mutating func stay() throws { try #when(value == 0) }
                @Invariant var INVARIANT: Bool {
                    NEXT == Member.NEXT && VIEW == Set([Set([Member.NEXT, Member.k1]), Set([Member.VIEW])])
                }
            }
            """, declaration: "DirectiveValues")
        let nested: TLAValue = .set([.set([.constant("NEXT"), .constant("k1")]), .set([.constant("VIEW")])])
        let first = try #require(TLAStateProjection.Token(validating: "NEXT"))
        let second = try #require(TLAStateProjection.Token(validating: "VIEW"))
        let settings = try TLAStateProjection(validating: [
            .init(token: first, value: .constant("NEXT")), .init(token: second, value: nested)
        ])
        return try model.configured(with: settings).exported()
    }

    @Test("settings and property names move aside without renaming the model values")
    func configurationAliases() throws {
        let module = try directiveValues()
        let cfg = module.configuration
        #expect(!Parser.parseConfigFile(source: cfg).hasError)
        #expect(cfg.contains("CONSTANT NEXT_1 = NEXT\n"))
        #expect(cfg.contains("CONSTANT VIEW_1 = {{NEXT, k1}, {VIEW}}\n"))
        #expect(cfg.contains("CONSTANT __SwiftTLAKey_NEXT = NEXT\n"))
        #expect(cfg.contains("CONSTANT __SwiftTLAKey_VIEW = VIEW\n"))
        #expect(cfg.contains("INVARIANT INVARIANT__2\n"))
        #expect(module.tla.contains("INVARIANT__2 == NEXT_1 = __SwiftTLAKey_NEXT"))
    }

    @Test("Pinned TLC reads directive spellings in both scalar and nested model values", .enabled(if: pinnedTLCIsInstalled))
    func checksConfigurationAliases() throws {
        let key = try #require(TLAName("INVARIANT__2"))
        let bundle = try directiveValues().comparisonBundle(checking: [key], checkDeadlock: true)
        let result = try pinnedTLCDistinctStates(bundle, id: "directive-model-values")
        #expect(result.distinct == 1, "\(result.output)")
    }

    @Test("directive spellings remain bare model values in equality and nested set positions")
    func contextualModelValueBindings() {
        let text = """
        SPECIFICATION Spec
        CHECK_DEADLOCK TRUE
        CONSTANT Alias = NEXT
        CONSTANT Nat <- [ZSequences]Bound
        CONSTANT Keys = {{NEXT, k1}, {VIEW}}
        ACTION_CONSTRAINT Allowed
        INVARIANT Safe

        """
        let parsed = Parser.parseConfigFile(source: text)
        #expect(!parsed.hasError)
        let bindings = parsed.directives.compactMap { $0.as(ConfigConstantsDirectiveSyntax.self) }.flatMap(\.bindings)
        #expect(bindings.map(\.value.trimmedDescription) == ["NEXT", "Bound", "{{NEXT, k1}, {VIEW}}"])
        #expect(parsed.directives.last?.trimmedDescription == "INVARIANT Safe")
    }

    @Test("contextual model values do not allow unpromoted composite configuration values")
    func contextualModelValueRequiresLiteralBinding() {
        let mixed: TLAValue = .set([.constant("NEXT"), .tuple([.int(1)])])
        #expect(throws: EvidenceFormatError.self) { try export(mixed, as: "Set<Member>") }
    }

    @Test("TLC configuration literals retain their direct representation", arguments: [
        (TLAValue.int(0), "Int", "0"), (.int(1_000_000_000), "Int", "1000000000"),
        (.bool(true), "Bool", "TRUE"), (.string("jug"), "String", #""jug""#),
        (.constant("Jug"), "Member", "Jug"), (.set([.constant("Jug")]), "Set<Member>", "{Jug}"),
        (.set([.set([]), .set([.int(3), .int(5)])]), "Set<Set<Int>>", "{{}, {3, 5}}")])
    func preservesLiterals(_ input: (value: TLAValue, type: String, expression: String)) throws {
        let module = try export(input.value, as: input.type)
        #expect(module.configuration.contains("CONSTANT Input = \(input.expression)\n"))
        #expect(!module.tla.contains("__SwiftTLASetting0__ =="))
        #expect(!Parser.parseConfigFile(source: module.configuration).hasError)
    }

    @Test("a configuration-only encoded string opts into decoded TLC evidence")
    func encodedConfigurationString() throws {
        let module = try export(.string("é"), as: "String")
        let bundle = try module.comparisonBundle(checking: [], checkDeadlock: true)
        #expect(bundle.tla.contains(FormalStringEncoding.declaration))
        #expect(bundle.cfg.contains(#""__SwiftTLA_UTF8_V1__C3A9""#))
        #expect(bundle.usesFormalStringEncoding)

        let unmarkedExternal = TLAModuleBundle.external(root: .init(
            name: bundle.root.name, tla: "---- MODULE ConfigurationValue ----\n====\n", cfg: bundle.cfg))
        #expect(!unmarkedExternal.usesFormalStringEncoding)
    }

    @Test("nonliteral settings use collision-free definitions in both exports", arguments: [
        (TLAValue.function([:]), "[String: Int]", "<<>>"),
        (.function([.string("small"): .int(3), .string("big"): .int(5)]),
         "[String: Int]", #""big" :> 5 @@ "small" :> 3"#),
        (.tuple([.int(1), .int(2)]), "[Int]", "<<1, 2>>"),
        (.tuple([.constant("Jug")]), "[Member]", "<<Jug>>"),
        (.record(["count": .int(2)]), "Count", "[count |-> 2]"),
        (.function([.constant("Jug"): .constant("Jug")]), "[Member: Member]", "Jug :> Jug"),
        (.set([.tuple([.constant("Jug")])]), "Set<[Member]>", "{<<Jug>>}"),
        (.int(-1), "Int", "-1"), (.int(1_000_000_001), "Int", "1000000001"),
        (.int(Int(Int32.max)), "Int", "2147483647"),
        (.set([.int(1_000_000_001)]), "Set<Int>", "{1000000001}"),
        (.set([.function([.int(1): .int(2)])]), "Set<[Int: Int]>", "{1 :> 2}"),
        (.string("line\nbreak"), "String", #""line\nbreak""#), (.string("a\"b"), "String", #""a\"b""#),
        (.string("a\\b"), "String", #""a\\b""#),
        (.string("__SwiftTLASetting0\""), "String", #""__SwiftTLASetting0\"""#)])
    func substitutesCompositeValues(_ input: (value: TLAValue, type: String, expression: String)) throws {
        let module = try export(input.value, as: input.type)
        let selected = try module.comparisonBundle(checking: [], checkDeadlock: false)
        for configuration in [module.configuration, selected.cfg] {
            #expect(configuration.contains("CONSTANT Input <- __SwiftTLASetting0__\n"))
            #expect(!configuration.contains("CONSTANT Input ="))
            #expect(!Parser.parseConfigFile(source: configuration).hasError)
        }
        #expect(module.tla.contains("\n__SwiftTLASetting0__ == \(input.expression)\n"))
        #expect(module.tla == selected.tla)
    }

    @Test("formal records keep keys that cannot name Swift properties", arguments: [
        (TLAValue.record(["WF_z": .int(1)]), #"[__tla_fn_0 \in {"WF_z"} |-> 1]"#),
        (.record(["SF_z": .bool(true)]), #"[__tla_fn_0 \in {"SF_z"} |-> TRUE]"#),
        (.record(["_1": .constant("Jug")]), #"[__tla_fn_0 \in {"_1"} |-> Jug]"#),
        (.record(["field with space": .int(2)]), #"[__tla_fn_0 \in {"field with space"} |-> 2]"#),
        (.record(TLARecord([])), #"[__tla_fn_0 \in {} |-> TRUE]"#),
        (.record(["é": .int(2)]), #"[__tla_fn_0 \in {"__SwiftTLA_UTF8_V1__C3A9"} |-> 2]"#),
        (.record(["e\u{301}": .int(2)]), #"[__tla_fn_0 \in {"__SwiftTLA_UTF8_V1__65CC81"} |-> 2]"#),
        (.record(["Jug": .constant("Jug")]), "[Jug |-> Jug]")])
    func formalRecordKeys(_ input: (value: TLAValue, expression: String)) throws {
        #expect(try TLAExpressionSource.literal(input.value).description == input.expression)
    }

    private func export(_ input: TLAValue, as type: String) throws -> ExportedModule {
        let model = try checkedModel(source: """
            enum Member: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
                case Jug
                static let finiteValues = allCases
                var tlaValue: TLAValue { .constant(rawValue) }
                init?(formalValue: TLAValue) {
                    guard case .constant(let name) = formalValue else { return nil }
                    self.init(rawValue: name)
                }
            }
            struct Count { let count: Int }
            @TLAModel struct ConfigurationValue {
                let Input: \(type)
                private(set) var __SwiftTLASetting0 = 0
                private(set) var __SwiftTLASetting0_ = 0
                @Action mutating func advance() { __SwiftTLASetting0 = 1 }
            }
            """, declaration: "ConfigurationValue")
        let token = try #require(TLAStateProjection.Token(validating: "Input"))
        let settings = try TLAStateProjection(validating: [.init(token: token, value: input)])
        return try model.configured(with: settings).exported()
    }
}
