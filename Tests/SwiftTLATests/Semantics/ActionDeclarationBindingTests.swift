import Foundation
import SwiftTLA
import Testing
@testable import SwiftTLACompiler

struct ActionDeclarationBindingTests {
    @Test("Action definitions bind by their originating declaration and appear in authored order")
    func definitionOrder() throws {
        let source = ["putFirst", "putSecond", "reset"].map { name in
            NamedAction(name: name, body: .unchanged(.named("value")))
        }
        let declarations = SourceActionDeclarations(source, controlLocations: [])
        let foreign = SourceActionDeclarations(source, controlLocations: [])
        let variable = VariableID(ordinal: 0)
        let definitions = declarations.entries.enumerated().map { index, declaration in
            declaration.definition(bindings: [], body: .assign(variable, .value(.integer(index + 1))))
        }
        let outside = foreign.entries[1].definition(bindings: [], body: .assign(variable, .value(.integer(2))))
        let ordered = try declarations.resolve([definitions[2], definitions[0], definitions[1]])
        #expect(ordered.map(\.declaration.name) == ["putFirst", "putSecond", "reset"])
        #expect(ordered.map(\.id.ordinal) == [0, 1, 2])
        for (index, action) in ordered.enumerated() {
            guard case .assign(let target, let value) = action.body else {
                Issue.record("Expected the bound assignment")
                continue
            }
            #expect(target == variable)
            #expect(value.operation == .value(.integer(index + 1)))
        }
        for (invalid, detail) in [
            ([definitions[0], definitions[2]], "no definition"),
            ([definitions[0], definitions[1], definitions[1], definitions[2]], "more than one definition"),
            ([definitions[0], outside, definitions[2]], "foreign action declaration scope")
        ] {
            do {
                _ = try declarations.resolve(invalid)
                Issue.record("Expected a definition-binding diagnostic for \(detail)")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.code == .compilationIdentityMismatch)
                #expect(diagnostic.path == "actions.putSecond")
                #expect(diagnostic.actual.contains(detail))
            }
        }
    }

    @Test("Public send, successor visits, formal labels and fairness read the same action declaration")
    func consumers() throws {
        let original = try ActionDeclarationBindingModel.Machine.makeMachine()
        let successors = try original.successors()
        #expect(successors.map(\.action) == [.putFirst, .putSecond, .reset])
        #expect(successors.map(\.machine.state.value) == [1, 2, 0])
        for successor in successors {
            var sent = original
            try sent.send(successor.action)
            #expect(sent.snapshot == successor.machine.snapshot)
        }
        #expect(try successors.map { try original.formalCall(for: $0.action).name } == ["putFirst", "putSecond", "reset"])
        let model = try compiledFixture(ActionDeclarationBindingModel.self, in: "ActionDeclarationBindingFixtures.swift")
        let behavior = model.program.behavior
        let fairness = try #require(behavior.fairness.first)
        guard case .action(let id) = fairness.scope else {
            Issue.record("Expected fairness on the second action")
            return
        }
        #expect(behavior.fairness.count == 1)
        #expect(!fairness.isStrong)
        #expect(model.program[id].declaration.name == "putSecond")
    }

    @Test("Configured TLC rejects a swap of equal-signature action definitions",
          .enabled(if: pinnedTLCIsInstalled), arguments: [false, true])
    func configuredTransitionLabels(swapped: Bool) throws {
        let model = try compiledFixture(ActionDeclarationBindingModel.self, in: "ActionDeclarationBindingFixtures.swift")
        let rendered = try model.render()
        let bundle = try rendered.tlaBundle(checking: [], checkDeadlock: false)
        guard case let .compiled(_, _, imports) = bundle.provenance else {
            Issue.record("Expected compilation provenance for the action fixture")
            return
        }
        var root = bundle.root.tla
        if swapped {
            let first = "\nputFirst =="
            let second = "\nputSecond =="
            let temporary = "\nSwappedAction =="
            try #require(root.components(separatedBy: first).count == 2)
            try #require(root.components(separatedBy: second).count == 2)
            try #require(!root.contains(temporary))
            root = root.replacingOccurrences(of: first, with: temporary)
                .replacingOccurrences(of: second, with: first)
                .replacingOccurrences(of: temporary, with: second)
        }
        let wrapper = "ActionDeclarationBindingProbe"
        let probe = #"""
            ---- MODULE \#(wrapper) ----
            EXTENDS \#(bundle.root.name), TLC
            CorrectLabels ==
                /\ ENABLED (putFirst /\ value' = 1)
                /\ ~ENABLED (putFirst /\ value' /= 1)
                /\ ENABLED (putSecond /\ value' = 2)
                /\ ~ENABLED (putSecond /\ value' /= 2)
                /\ ENABLED (reset /\ value' = 0)
                /\ ~ENABLED (reset /\ value' /= 0)
            ====
            """#
        let modules = bundle.files.map { ($0.name, $0.name == bundle.root.name ? root : $0.tla) } + [(wrapper, probe)]
        let dependencies = imports + [.init(importingModule: wrapper, importedModule: bundle.root.name, structuralPath: [])]
        let result = try pinnedTLCRun(modules: modules, root: wrapper, cfg: """
            INIT Init
            NEXT Next
            CHECK_DEADLOCK FALSE
            INVARIANT CorrectLabels
            """, id: swapped ? "action-declarations-swapped" : "action-declarations-original", dependencies: dependencies)
        if swapped {
            #expect(result.outcome == .safetyViolation, "\(result.output)")
            #expect(result.output.contains("Invariant CorrectLabels is violated"), "\(result.output)")
        } else {
            #expect(result.outcome == .completed, "\(result.output)")
            #expect(result.output.contains("3 distinct states found"), "\(result.output)")
        }
    }
}
