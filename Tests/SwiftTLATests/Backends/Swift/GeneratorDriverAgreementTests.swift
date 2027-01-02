@testable import CheckFixtures
@_spi(Checking) import SwiftTLA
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
        let decl = try #require(Parser.parse(source: generated).statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
        let functions = decl.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        #expect(functions.filter { $0.name.text == "visitOutcomes" }.count == 1)
        #expect(functions.filter { $0.name.text == "_initialStates" }.count == 1)
        // SwiftSyntax lacks the compiler's type inference for accessors.
        // Supply the authored literal types independently of the generated storage.
        var compiler = expand(file, uniqueNamePrefix: compilerNames)
        for (field, type) in [("on", "Boolean"), ("cursor", "Integer"), ("total", "Integer")] {
            compiler = compiler.replacingOccurrences(of: "private(set) var \(field) {",
                with: "private(set) var \(field): SwiftTLA.TLAValue.\(type)LiteralType {")
        }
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
        let members = try CompiledModel(fixtureSource: source, declarationNamed: name, fileName: Self.absolutePath,
            fileID: "Model/\(Self.fixture.lastPathComponent)")
            .nativeMembers()
        #expect(members.contains { $0.as(FunctionDeclSyntax.self)?.name.text == "step" })
        let expanded = try #require(Parser.parse(source: generator).statements.lazy
            .compactMap { $0.item.as(StructDeclSyntax.self) }.first { $0.name.text == name })
        let declarations = expanded.memberBlock.members
        // Find the emitted block by the actual transition producer. Other
        // macro roles may add declarations before or after this block.
        func producesSteps(_ declaration: DeclSyntax) -> Bool {
            declaration.as(FunctionDeclSyntax.self)?.name.text == "visitOutcomes"
        }
        let offset = try #require(members.firstIndex(where: producesSteps))
        let producer = try #require(declarations.firstIndex { producesSteps($0.decl) })
        let start = try #require(declarations.index(producer, offsetBy: -offset, limitedBy: declarations.startIndex))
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
        // The cases as declared, once each; `_authoredDomain` puts them in the canonical (TLA+) order when it runs.
        let expected = "SwiftTLA._authoredDomain([Signal.`zeta`, Signal.`alpha`, Signal.`middle`] as [Signal])"
        var expansions: [String] = []
        for _ in 0..<3 {
            // The machine is what the macro writes for the model.
            let file = Parser.parse(source: source)
            let context = BasicMacroExpansionContext()
            let generated = try MacroExpansionHost.expandEngineModel(file, in: context)
            #expect(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
            // Written once, in one generated domain that guarding a sent action, guarding it in place (`_admits`) and
            // enumerating action candidates all read.
            #expect(generated.components(separatedBy: expected).count == 2)
            #expect(generated.components(separatedBy: "Self._domain_inferred_0").count == 3)
            #expect(generated.components(separatedBy: "_swiftTLADomain_explicitArray_0(contains:").count == 2)
            #expect(generated.components(separatedBy: "_swiftTLADomain_explicitSet_0(contains:").count == 2)
            #expect(generated.contains("SwiftTLA._authoredDomain(Signal.allCases)"))
            #expect(generated.contains("SwiftTLA._authoredDomain(Set(Signal.allCases))"))
            expansions.append(generated)
        }
        #expect(Set(expansions).count == 1)
    }

    @Test("A holder enumerates and admits the same configured keys and Boolean flags")
    func holderAdmission() throws {
        typealias Holder = AdmissionHolder<Int>
        let start = try _CheckedSubject<Holder>(configuredWith: .init(keys: [2, 5]))
        let initial = try start._systemModel()
        var live = try Holder(configuredWith: .init(keys: [2, 5]))
        #expect(try !live.isEnabled(.begin(key: 3, flag: true)))
        try live.send(.begin(key: 5, flag: true))
        #expect(live.ran && live.child.entered)
        let smaller = try Holder(configuredWith: .init(keys: [2]))
        #expect(initial.structuralIdentity != smaller.structuralIdentity)
        #expect(try _heldFormal(Holder.self, initial) == _heldFormal(Holder.self, smaller))

        let candidates = try start.actionCandidates()
        let expected: [_CheckedSubject<Holder>.Action: Bool] = [
            .begin(key: 2, flag: false): false, .begin(key: 2, flag: true): true,
            .begin(key: 5, flag: false): false, .begin(key: 5, flag: true): true
        ]
        #expect(candidates.count == expected.count && Set(candidates) == Set(expected.keys))
        let outside = _CheckedSubject<Holder>.Action.begin(key: 3, flag: true)
        #expect(try start.successors(for: outside).isEmpty)
        var refused = initial
        let admitted = refused._apply(outside)
        #expect(!admitted)
        #expect(refused.structuralIdentity == initial.structuralIdentity)

        let started = try #require(TLAStateProjection.Token(validating: "self_started"))
        #expect(try _heldFormal(Holder.self, initial).value(for: started) == .bool(false))
        for (action, flag) in expected {
            var held = initial
            let took = held._apply(action)
            try #require(took)
            var checked = start
            try checked.step(action)
            #expect(try start._systemStored(held).snapshot == checked.snapshot)
            let after = try checked._systemModel()
            #expect(after.child.entered)
            // With a false flag only the child changed. The holder must still have a distinct key.
            #expect(after.structuralIdentity != initial.structuralIdentity)
            #expect(after.ran == flag)
            #expect(try _heldFormal(Holder.self, held).value(for: started) == .bool(flag))
            #expect(try !checked.isEnabled(action))
        }
    }

    @Test("A holder's process position survives each snapshot and agrees with the formal state")
    func holderProcessProjection() throws {
        var machine = try _CheckedSubject<TallyDesk>(configuredWith: .init())
        var held = try machine._systemModel()
        let pc = try #require(TLAStateProjection.Token(validating: "position"))
        for (ticks, label) in ["tick", "tock", "Done"].enumerated() {
            let loaded = try machine._systemModel()
            #expect(loaded.ticks == ticks && held.ticks == ticks)
            #expect(!loaded.lamp.on)
            #expect(loaded.position == held.position)
            let projection = try _heldFormal(TallyDesk.self, held)
            #expect(projection.value(for: pc) == .string(label))
            #expect(try _heldFormal(TallyDesk.self, loaded) == projection)
            #expect(try machine._systemStored(held).snapshot == machine.snapshot)
            if ticks < 2 {
                let step = try #require(try machine.successors().first)
                let turns = held._turnList
                let moved = turns.contains { held._take($0) }
                try #require(moved)
                machine = step.machine
            }
        }
        #expect(held.position == .finished)
    }

    @Test("The generator retains an authored name that resembles a generated-member marker")
    func preservesAuthoredAlias() throws {
        let source = try String(contentsOf: Self.fixture, encoding: .utf8)
        let anchor = "struct SourceLayoutModel {"
        try #require(source.components(separatedBy: anchor).count == 2)
        let alias = "typealias `__swiftTLAGeneratorMember0` = Swift.Void"
        let (generator, compiler) = try Self.expansions(source.replacingOccurrences(of: anchor, with: "\(anchor)\n    \(alias)"))
        #expect(generator.components(separatedBy: alias).count == 2)
        #expect(compiler == generator)
    }

    @Test("both expansion hosts use the authored defaults and expose supplied values")
    func stateDefaultHelpers() throws {
        let fixture = testSourceFile("GeneratorDriverAgreementFixtures.swift")
        let (generator, compiler) = try Self.expansions(try String(contentsOf: fixture, encoding: .utf8))
        #expect(!generator.contains("__macro_local_"))
        #expect(compiler == generator)
        let start = try PublicStateDefaults(configuredWith: .init())
        #expect(start == PublicStateDefaults())
        #expect(start.count == 2 && start.open)
        let supplied = PublicStateDefaults(count: 3, open: false)
        #expect(supplied.count == 3 && !supplied.open)
    }
}
