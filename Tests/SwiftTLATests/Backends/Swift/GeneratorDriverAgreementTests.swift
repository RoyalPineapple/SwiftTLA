import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import Testing
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

/// The compiler plugin, swifttla-generate and `CompiledModel` write the same Swift for one model.
///
/// All three run the same expansion code; only the host differs. The compiler's host names unique identifiers with
/// its own mangling, swifttla-generate's host names them `__macro_local_…`, and `CompiledModel` has no host. Given
/// the same source identity and local file mapping, none of that may reach the generated text.
@Suite("Every driver generates the same Swift for a model")
struct GeneratorDriverAgreementTests {
    static let fixture = testSourceFile("SourceLayoutIndependentOutputFixtures.swift")
    static let absolutePath = "/Users/builder/Projects/Model/Sources/Model/" + fixture.lastPathComponent
    /// A unique-name scheme unlike swifttla-generate's, as the compiler's is.
    static let compilerNames = "$s15CompilerFixture"

    /// The stock SwiftSyntax host expands every role in `file` with the compiler-shaped unique-name scheme.
    static func expand(_ file: SourceFileSyntax, uniqueNamePrefix: String) -> String {
        let context = BasicMacroExpansionContext(expansionDiscriminator: uniqueNamePrefix,
            sourceFiles: [file: .init(moduleName: "Model", fullFilePath: absolutePath)])
        let expanded = file.expand(macroSpecs: MacroExpansionHost.macros, contextGenerator: { node in
            BasicMacroExpansionContext(sharingWith: context, lexicalContext: node.allMacroLexicalContexts())
        }, indentationWidth: .spaces(4))
        #expect(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
        return expanded.description
    }

    /// Expands every macro in `source` as swifttla-generate does, and as a host shaped like the compiler does, both
    /// given the absolute path.
    static func expansions(_ source: String) throws -> (generator: String, compiler: String) {
        let file = Parser.parse(source: source)
        let context = BasicMacroExpansionContext(expansionDiscriminator: "__macro_local_",
            sourceFiles: [file: .init(moduleName: "Model", fullFilePath: absolutePath)])
        let generated = try MacroExpansionHost.expandEngineModel(file, in: context)
        #expect(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
        let model = try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
        // The stock in-process expander can lose the enclosing name on a synthesized State.
        // Require the real generator to target the nested State and correct only the simulated host.
        let target = "extension \(model.name.text).State: SwiftTLA._AuthoredModelState"
        #expect(generated.components(separatedBy: target).count == 2)
        let compiler = expand(file, uniqueNamePrefix: compilerNames)
            .replacingOccurrences(of: "extension State: SwiftTLA._AuthoredModelState", with: target)
        return (generated, compiler)
    }

    /// Where two lists of members' tokens first differ, with the next tokens of each.
    static func firstDifference(_ left: [[String]], _ right: [[String]]) -> String {
        for (member, (lhs, rhs)) in Array(zip(left, right)).enumerated() where lhs != rhs {
            let token = Array(zip(lhs, rhs)).firstIndex { $0.0 != $0.1 } ?? min(lhs.count, rhs.count)
            return "member \(member), token \(token): \(lhs.dropFirst(token).prefix(12)) vs \(rhs.dropFirst(token).prefix(12))"
        }
        return "\(left.count) vs \(right.count) members"
    }

    static func tokens(_ syntax: some SyntaxProtocol) -> [String] {
        syntax.tokens(viewMode: .sourceAccurate).map(\.text)
    }

    @Test("the plugin's host, swifttla-generate and CompiledModel write the same machine for a model with authored arms")
    func machineMembers() throws {
        let source = try String(contentsOf: Self.fixture, encoding: .utf8)
        let (generator, compiler) = try Self.expansions(source)
        #expect(generator.contains(".init(file: \"\(Self.absolutePath)\", line: "))
        #expect(!generator.contains("__macro_local_"))
        #expect(compiler == generator)

        try Self.compareMembers(source, named: "SourceLayoutModel", generator: generator)
    }

    @Test("CompiledModel emits the same public step and machine bridge as both macro hosts")
    func inputStep() throws {
        let source = """
        import SwiftTLA
        import SwiftTLAMacros
        @TLAModel
        struct SwitchInput {
            private(set) var on = false
            @Action mutating func set(_ value: Bool) { on = value }
        }
        """
        let (generator, compiler) = try Self.expansions(source)
        #expect(compiler == generator)
        try Self.compareMembers(source, named: "SwitchInput", generator: generator)
    }

    private static func compareMembers(_ source: String, named name: String, generator: String) throws {
        // CompiledModel writes Machine and its adjacent aliases. Locate that block by name so
        // the macro can add initializers and other members after it.
        let members = try CompiledModel(fixtureSource: source, declarationNamed: name, fileName: Self.absolutePath,
            fileID: "Model/\(Self.fixture.lastPathComponent)")
            .nativeMembers()
        #expect(members.contains { $0.as(FunctionDeclSyntax.self)?.name.text == "step" })
        let expanded = try #require(Parser.parse(source: generator).statements.lazy
            .compactMap { $0.item.as(StructDeclSyntax.self) }.first { $0.name.text == name })
        let declarations = expanded.memberBlock.members
        let start = try #require(declarations.firstIndex { $0.decl.as(StructDeclSyntax.self)?.name.text == "Machine" })
        let inserted = declarations[start...].prefix(members.count).map { Self.tokens($0.decl) }
        let written = members.map { Self.tokens($0) }
        #expect(inserted == written, "\(Self.firstDifference(inserted, written))")
    }

    @Test("finite action domains emit their members once in canonical order and explicit domains retain their source")
    func canonicalActionDomains() throws {
        let source = """
        import SwiftTLA
        import SwiftTLAMacros
        @TLAModel
        struct StableEnumActionDomain {
            enum Signal: String, CaseIterable, Sendable {
                case zeta = "z"
                case alpha = "a"
                case middle = "m"
            }
            private(set) var chosen: Signal = .zeta
            @Action mutating func inferred(_ signal: Signal) { chosen = signal }
            @Action mutating func explicitArray(@In(Signal.allCases) _ signal: Signal) { chosen = signal }
            @Action mutating func explicitSet(@In(Set(Signal.allCases)) _ signal: Signal) { chosen = signal }
        }
        """
        let expected = "SwiftTLA._authoredDomain([Signal.`alpha`, Signal.`middle`, Signal.`zeta`] as [Signal])"
        var expansions: [String] = []
        for _ in 0..<3 {
            let file = Parser.parse(source: source)
            let context = BasicMacroExpansionContext()
            let generated = try MacroExpansionHost.expandEngineModel(file, in: context)
            #expect(context.diagnostics.isEmpty)
            // Written once, in one generated domain that guarding a sent action, guarding it in place (`_admits`) and
            // enumerating action candidates all read.
            #expect(generated.components(separatedBy: expected).count == 2)
            #expect(generated.components(separatedBy: "Self._domain_inferred_0").count == 3)
            #expect(generated.components(separatedBy: "_swiftTLADomain_explicitArray_0(contains:").count == 2)
            #expect(generated.components(separatedBy: "_swiftTLADomain_explicitSet_0(contains:").count == 2)
            #expect(generated.contains("guard try Self._admits(action,"))
            #expect(generated.contains("SwiftTLA._authoredDomain(Signal.allCases)"))
            #expect(generated.contains("SwiftTLA._authoredDomain(Set(Signal.allCases))"))
            expansions.append(generated)
        }
        #expect(Set(expansions).count == 1)
    }

    @Test("A holder checks its arguments on the declared model and uses the same domains for enumeration")
    func holderAdmission() throws {
        let owner = #"""
            @TLAModel struct Parent<Key: TLAKey> {
                let keys: Set<Key>
                @Owned private(set) var child = Child()
                @TLAName("self_started") private(set) var ran = false
                init(keys: Set<Key>) { self.keys = keys }
                @Action mutating func begin(@In(\Self.keys) key: Key, flag: Bool) throws {
                    try child.begin()
                    ran = flag
                }
            }
            """#
        let child = """
            @TLAModel struct Child {
                private(set) var entered = false
                @Action mutating func begin() throws {
                    try #when(!entered)
                    entered = true
                }
            }
            """
        let target = try MacroExpansionHost.EngineTarget(names: ["Parent.swift", "Child.swift"]) { name in
            try MacroExpansionHost.parseEngineSource(name == "Parent.swift" ? owner : child)
        }
        let source = try #require(target.expand(only: "Parent.swift").first?.source)
        let parent = try #require(Parser.parse(source: source).statements.compactMap {
            $0.item.as(StructDeclSyntax.self)
        }.first { $0.name.text == "Parent" })
        let members = parent.memberBlock.members.map(\.decl)
        let machine = try #require(members.compactMap { $0.as(StructDeclSyntax.self) }.first { $0.name.text == "OwnMachine" })
        let fields = try #require(members.compactMap { $0.as(FunctionDeclSyntax.self) }.first {
            $0.name.text == "_heldFields"
        })
        #expect(!machine.description.contains("func _heldFields"))
        #expect(!source.contains("OwnMachine._heldFields"))
        #expect(members.compactMap { $0.as(VariableDeclSyntax.self) }.contains {
            $0.bindings.first?.pattern.trimmedDescription == "__swifttlaFormalProjectionTokens"
        })
        #expect(!machine.description.contains("static var __swifttlaFormalProjectionTokens"))
        #expect(!machine.description.contains("static let __swifttlaFormalProjectionTokens"))
        #expect(!source.contains("OwnMachine.__swifttlaFormalProjectionTokens"))
        #expect(!machine.description.contains("Self.__swifttlaFormalProjectionTokens"))
        #expect(machine.description.contains("_nativeFormalProjectionToken(Parent.__swifttlaFormalProjectionTokens, at: 0)"))
        #expect(!fields.description.contains("OwnMachine"))
        #expect(!machine.description.contains("static func _nativeFormalVisit"))
        #expect(source.contains("Parent._nativeFormalVisit"))
        #expect(source.contains("_nativeFormalProjectionToken(validating: \"self_started\")"))
        #expect(fields.description.contains("left.ran, right.ran, Parent._nativeFormalVisit"))
        #expect(!source.contains("_heldFormal(OwnMachine.self"))
        #expect(source.contains("_heldFormal(Self.self, self)"))
        #expect(fields.description.contains("visitor.setting(left.`keys`, right.`keys`)"))
        #expect(fields.description.contains("SwiftTLA._ownedIdentity(left.`child`)"))
        #expect(!machine.description.contains("func _admits("))
        #expect(members.compactMap { $0.as(FunctionDeclSyntax.self) }.filter { $0.name.text == "_admits" }.count == 1)
        let candidates = try #require(members.compactMap { $0.as(FunctionDeclSyntax.self) }.first {
            $0.name.text == "_visitActionCandidates"
        })
        #expect(candidates.description.contains("_ visit: (Action) throws -> Void"))
        #expect(!machine.description.contains("func _visitActionCandidates("))
        #expect(!source.contains("OwnMachine._visitActionCandidates"))
        #expect(source.contains("Self._visitActionCandidates(model: .success(self))"))
        #expect(machine.description.contains("Parent._visitActionCandidates(model: _loaded, _visitAction)"))
        #expect(source.contains("typealias StepInput = Action"))
        #expect(source.contains("Self._admits(_own, on: self)"))
        #expect(source.contains("Parent._admits(action, on: _loaded.get())"))
        #expect(source.components(separatedBy: "Parent._domain_begin_1.contains(").count == 2)
        #expect(source.components(separatedBy: "_swiftTLADomain_begin_0(contains:").count == 2)
        #expect(source.contains("static var _domain_begin_1"))
    }

    @Test("A holder converts its authored process position once for projection and snapshot storage")
    func holderProcessProjection() throws {
        let owner = """
            @TLAModel struct TallyDesk {
                @Owned private(set) var lamp = Lamp()
                private(set) var ticks = 0

                @Process private static func run() async throws {
                    try await tick()
                    try await tock()
                }
                @Step private mutating func tick() { ticks += 1 }
                @Step private mutating func tock() { ticks += 1 }
            }
            """
        let child = """
            @TLAModel struct Lamp {
                private(set) var on = false
                @Action mutating func toggle() { on = !on }
            }
            """
        let target = try MacroExpansionHost.EngineTarget(names: ["Desk.swift", "Lamp.swift"]) { name in
            try MacroExpansionHost.parseEngineSource(name == "Desk.swift" ? owner : child)
        }
        let source = try #require(target.expand(only: "Desk.swift").first?.source)
        let parent = try #require(Parser.parse(source: source).statements.compactMap {
            $0.item.as(StructDeclSyntax.self)
        }.first { $0.name.text == "TallyDesk" })
        let members = parent.memberBlock.members.map(\.decl)
        let machine = try #require(members.compactMap { $0.as(StructDeclSyntax.self) }.first { $0.name.text == "OwnMachine" })
        let functions = members.compactMap { $0.as(FunctionDeclSyntax.self) }
        let fields = try #require(functions.first { $0.name.text == "_heldFields" })
        let positions = functions.filter { $0.name.text == "_authoredLocation" }
        #expect(positions.count == 1)
        let conversion = try #require(positions.first)
        #expect(conversion.description.contains("case .`tick`"))
        #expect(conversion.description.contains("case .`tock`"))
        #expect(conversion.description.contains("case .finished"))
        #expect(fields.description.contains("TallyDesk._authoredLocation(left._swiftTLAPosition)"))
        #expect(!fields.description.contains("OwnMachine"))
        #expect(!machine.description.contains("func _authoredLocation"))
        #expect(machine.description.contains("TallyDesk._authoredLocation("))
        #expect(functions.filter { $0.name.text == "_authoredPosition" }.count == 1)
        #expect(!machine.description.contains("func _authoredPosition"))
        #expect(machine.description.contains("TallyDesk._authoredPosition("))
    }

    @Test("The generator retains an authored name that resembles a generated-member marker")
    func preservesAuthoredAlias() throws {
        let source = try String(contentsOf: Self.fixture, encoding: .utf8)
        let anchor = "struct SourceLayoutModel {"
        try #require(source.components(separatedBy: anchor).count == 2)
        let alias = "typealias `__swiftTLAGeneratorMember0` = Swift.Void"
        let (generator, compiler) = try Self.expansions(source.replacingOccurrences(of: anchor, with: "\(anchor)\n    \(alias)"))
        #expect(generator.components(separatedBy: alias).count == 2)
        #expect(generator.contains("public struct Machine:"))
        #expect(compiler == generator)
    }

    @Test("a public State's default helpers have the same names whichever host expands them")
    func stateDefaultHelpers() throws {
        let fixture = testSourceFile("GeneratorDriverAgreementFixtures.swift")
        let (generator, compiler) = try Self.expansions(try String(contentsOf: fixture, encoding: .utf8))
        #expect(generator.contains("_swiftTLAStateDefault_count()"))
        let tokens = Self.tokens(Parser.parse(source: generator))
        #expect(!tokens.contains("Fields"))
        #expect(!tokens.contains("InitialDomains"))
        #expect(!tokens.contains("initially"))
        #expect(!tokens.contains("_fields"))
        #expect(!generator.contains("__macro_local_"))
        #expect(compiler == generator)
        // The plugin compiled the same helpers into this test target.
        #expect(PublicStateDefaults.State().count == 2)
        #expect(PublicStateDefaults.State().open)
    }
}
