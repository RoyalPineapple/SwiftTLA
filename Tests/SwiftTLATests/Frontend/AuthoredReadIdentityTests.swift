import Foundation
import SwiftBasicFormat
import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLACompiler
import Testing
import UpstreamParity

struct AuthoredReadIdentityTests {
    private static let model = "DistinctWriteReadModel"
    private static let declarations = """
        struct State {
            var x = 0
            var y = 0
            var z = 0
        }
        enum Action: Hashable, Sendable { case copy(other: Int) }
        """

    private struct Capture {
        let name: String
        let value: String
    }

    private func compile() throws -> CompiledModel {
        try CompiledModel(fixtureSource: """
            enum \(Self.model) {
                \(Self.declarations)
                static var spec: TLASpec {
                    #spec(State.self, actions: Action.self) { state in
                        Do(Action.Label.copy, over: IntRange(1, through: 2)) { other in
                            Assign(state.x, to: 1)
                            Assign(state.y, to: other)
                            Assign(state.z, to: state.x)
                        }
                    }
                }
            }
            """, declarationNamed: Self.model)
    }

    private func swiftCaptures(_ source: String) throws -> [Capture] {
        let parsed = Parser.parse(source: source)
        try #require(!parsed.hasError)
        let machine = try #require(parsed.statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == "Machine" })
        let step = try #require(machine.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "_step0" })
        let evaluate = try #require(step.body?.statements.compactMap { $0.item.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "evaluate" })
        let captures: [Capture] = try #require(evaluate.body).statements.compactMap { item in
            guard let binding = item.item.as(VariableDeclSyntax.self)?.bindings.first,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                  name.hasPrefix("___atomic_"), let initializer = binding.initializer else { return nil }
            return Capture(name: name, value: initializer.value.trimmedDescription)
        }
        try #require(captures.count == 3)
        try #require(Set(captures.map(\.name)).count == 3)
        return captures
    }

    private func tlaCaptures(_ source: String, action: String) throws -> [Capture] {
        let module = try ConfiguredInt64.checkingModuleView(source)
        let definition = try #require(module.split(separator: "\n").first { $0.hasPrefix("\(action)(") })
        let lets = #/\bLET ([A-Za-z_][A-Za-z_0-9]*) == ([A-Za-z_0-9]+) IN\b/#
        let captures = definition.matches(of: lets).map { Capture(name: String($0.1), value: String($0.2)) }
        try #require(captures.count == 3)
        try #require(Set(captures.map(\.name)).count == 3)
        return captures
    }

    private func replaceRead(in source: String, from original: String, to changed: String) throws -> String {
        try #require(source.components(separatedBy: original).count == 2, "\(original)")
        return source.replacingOccurrences(of: original, with: changed)
    }

    private func checkTLARead(_ rendered: RenderedSpecification) throws -> String {
        let action = try #require(rendered.actions.first { $0.sourceName == "copy" }).emittedBaseName
        let original = rendered.tlaBundle.root.tla
        let captures = try tlaCaptures(original, action: action)
        #expect(captures[0].value == "1")
        #expect(captures[2].value == captures[0].name)
        let mutated = try replaceRead(in: original,
            from: "LET \(captures[2].name) == \(captures[0].name) IN",
            to: "LET \(captures[2].name) == \(captures[1].name) IN")
        let changed = try tlaCaptures(mutated, action: action)
        #expect(changed[2].value != changed[0].name)
        #expect(changed[2].value == changed[1].name)
        return mutated
    }

    @Test func equalValuesCannotSubstituteForTheAuthoredWriteDeclaration() throws {
        let compiled = try compile()
        let original = try compiled.nativeMembers().map { $0.formatted().description }.joined(separator: "\n")
        let captures = try swiftCaptures(original)
        #expect(captures[0].value == "1")
        #expect(captures[2].value == captures[0].name)
        let mutated = try replaceRead(in: original,
            from: "let \(captures[2].name) = \(captures[0].name)",
            to: "let \(captures[2].name) = \(captures[1].name)")
        let changed = try swiftCaptures(mutated)
        #expect(changed[2].value != changed[0].name)
        #expect(changed[2].value == changed[1].name)
        _ = try checkTLARead(compiled.render())

        let wrong = "WrongWriteReadModel"
        let external = """
            import SwiftTLA
            import SwiftTLAMacros
            enum \(Self.model) {
                @_TLAState
                \(Self.declarations)
                \(original)
            }
            enum \(wrong) {
                @_TLAState
                \(Self.declarations)
                \(mutated.replacingOccurrences(of: Self.model, with: wrong))
            }
            @main struct Client {
                static func main() throws {
                    for other in [1, 2] {
                        var original = try \(Self.model).Machine.makeMachine()
                        var changed = try \(wrong).Machine.makeMachine()
                        try original.send(.copy(other: other))
                        try changed.send(.copy(other: other))
                        print(original.state.x, original.state.y, original.state.z, changed.state.x, changed.state.y, changed.state.z)
                    }
                }
            }
            """
        let client = try runExternalGeneratedConsumer(external)
        try #require(client.status == 0, "\(client.output)")
        #expect(client.output.split(separator: "\n") == ["1 1 1 1 1 1", "1 2 1 1 2 2"])
    }

    @Test(.enabled(if: pinnedTLCIsInstalled))
    func emittedActionAndReadSubstitutionAreDistinguishedByTLC() throws {
        let rendered = try compile().render()
        let bundle = rendered.tlaBundle
        let mutant = try checkTLARead(rendered)
        let actions = rendered.actions.filter { $0.sourceName == "copy" }
        try #require(actions.count == 2)
        func number(_ value: Int) -> String {
            bundle.usesConfiguredInt64 ? ConfiguredInt64.literal(value) : String(value)
        }
        let probe = "DistinctWriteReadProbe"
        let source = """
            ---- MODULE \(probe) ----
            EXTENDS \(bundle.root.name), TLC
            ProbeNext == (z = \(number(0))) /\\ (\(actions.map(\.emittedInvocationName).joined(separator: " \\/ ")))
            Expected == (z = \(number(0))) \\/ (x = \(number(1)) /\\ z = \(number(1)) /\\ y \\in {\(number(1)), \(number(2))})
            ExpectedStates == TLCGet("stats").distinct = 3
            ====
            """
        let cfg = """
            INIT Init
            NEXT ProbeNext
            CHECK_DEADLOCK FALSE
            INVARIANT Expected
            POSTCONDITION ExpectedStates
            """
        try #require(bundle.imports.isEmpty)
        for (root, changed) in [(bundle.root.tla, false), (mutant, true)] {
            let result = try pinnedTLCRun(modules: [(bundle.root.name, root), (probe, source)],
                root: probe, cfg: cfg, id: "sibling-read-\(changed)",
                dependencies: [.init(importingModule: probe, importedModule: bundle.root.name, structuralPath: [])])
            if changed {
                try #require(result.outcome == .safetyViolation, "\(result.output)")
                try #require(result.output.contains("Invariant Expected is violated"), "\(result.output)")
                print("Semantic probe · wrong-writer · TLC=safetyViolation")
            } else {
                try #require(result.outcome == .completed, "\(result.output)")
                print("Semantic probe · original-writer · TLC=completed")
            }
        }
    }
}
