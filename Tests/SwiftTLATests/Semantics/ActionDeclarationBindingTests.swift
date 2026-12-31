import Foundation
import SwiftTLA
import Testing
@testable import SwiftTLACompiler

struct ActionDeclarationBindingTests {
    @Test("Public send, successor visits, formal labels and fairness read the same action declaration")
    func consumers() throws {
        let original = try ActionDeclarationBindingModel(configuredWith: .init())
        let successors = try original.successors()
        #expect(successors.map(\.action) == [.putFirst, .putSecond, .reset])
        #expect(successors.map(\.machine.value) == [1, 2, 0])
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
        let bundle = try CheckedTurn(machine: ActionDeclarationBindingModel.self, in: "ActionDeclarationBindingFixtures.swift").bundle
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
