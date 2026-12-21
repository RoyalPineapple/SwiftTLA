import SwiftTLACompilerSupport
import Foundation
import Testing
import SwiftTLAExport
@testable import UpstreamParity
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct GuardedStepExecutionTests {
    @Test("The first matching arm wins, unreached predicates stay lazy, and a trailing guard can reject the write")
    func prioritizedBranches() throws {
        for var machine in try PrioritizedStep.Machine.initialMachines() {
            let before = machine.snapshot
            if machine.state.input == 3 {
                #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try machine.step(.select) }
                #expect(machine.snapshot == before)
            } else {
                try machine.step(.select)
                #expect(machine.state.value == (machine.state.input == 0 ? 10 : 20))
            }
        }
    }

    @Test("Process and procedure guards suppress failing bodies and discard only blocked choice updates",
        arguments: [0, 1], [0, 1])
    func guardsProcessAndProcedure(entryReady: Int, bodyReady: Int) throws {
        let initial = try #require(try GuardedProcesses.Machine.initialMachines().first {
            $0.state.entryReady == entryReady && $0.state.bodyReady == bodyReady
        })
        let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: 100)
        #expect(graph.deadlockedStates.isEmpty == (entryReady == 1 && bodyReady == 1))
        #expect(graph.transitions.keys.filter { $0.state.value == 0 }.count == 1)
        for node in GuardedProcesses.Node.allCases {
            var machine = initial
            let enter = GuardedProcesses.Action.enter(process: node)
            #expect(try machine.isEnabled(enter) == (entryReady == 1))
            if entryReady == 0 {
                #expect(try machine.successors(for: enter).isEmpty)
                #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try machine.step(enter) }
                #expect(machine.snapshot == initial.snapshot)
                continue
            }
            try machine.step(enter)
            #expect(machine.state.value == 1)
            let prepare = GuardedProcesses.Action.procedure_choose_prepare(process: node)
            let body = GuardedProcesses.Action.procedure_choose_body(process: node)
            for other in GuardedProcesses.Node.allCases where other != node {
                #expect(try !machine.isEnabled(.procedure_choose_prepare(process: other)))
            }
            #expect(try machine.violatedInvariants(atLevel: 2).isEmpty)
            try machine.step(prepare)
            #expect(machine.state.value == (bodyReady == 1 ? 3 : 1))
            if bodyReady == 1 {
                #expect(try machine.isEnabled(prepare))
                #expect(try !machine.isEnabled(body))
                #expect(try machine.violatedInvariants(atLevel: 3).isEmpty)
                try machine.step(prepare)
                #expect(machine.state.value == 3)
            }
            #expect(try !machine.isEnabled(prepare))
            let before = machine.snapshot
            let successors = try machine.successors(for: body)
            #expect(try machine.isEnabled(body) == (bodyReady == 1))
            #expect(Set(successors.map { $0.state.value }) == (bodyReady == 1 ? [1, 2] : []))
            #expect(throws: bodyReady == 1 ? GeneratedMachineError.ambiguousAction : .noMatchingSuccessor) {
                try machine.step(body)
            }
            #expect(machine.snapshot == before)
            #expect(Set(graph.transitions[before, default: []].filter { $0.action == body }.map(\.target))
                == Set(successors.map(\.snapshot)))
            for successor in successors {
                #expect(try successor.isEnabled(.finish(process: node)))
                for other in GuardedProcesses.Node.allCases where other != node {
                    #expect(try successor.isEnabled(.enter(process: other)))
                    #expect(try !successor.isEnabled(.finish(process: other)))
                }
            }
        }
#if compiler(>=6.2)
        if entryReady == 1 && bodyReady == 1 {
            let source = testSourceFile("GuardedStepExecutionFixtures.swift")
            let rendered = try CheckedGraphSpecification(file: source.path, declaration: "GuardedProcesses")
            let module = rendered.tlaBundle.root
            let cfg = try #require(module.cfg)
            let authored = try Data(contentsOf: source)
            let parsed = Parser.parse(source: String(decoding: authored, as: UTF8.self))
            let declaration = try #require(parsed.statements.compactMap { $0.item.as(StructDeclSyntax.self) }
                .first { $0.name.text == String(describing: GuardedProcesses.self) })
            _ = try ModelSourceCompiler.parseAndVerify(declaration)
            try checkBooleanProcedureGuard(in: declaration)
            let workers = rendered.actions.filter { $0.sourceName == "procedure.choose.prepare" }
            try #require(workers.count == 2)
            let nativeCalls = try Set(GuardedProcesses.Node.allCases.map {
                try initial.formalCall(for: .procedure_choose_prepare(process: $0)).description
            })
            #expect(Set(workers.map(\.emittedInvocationName)) == nativeCalls)
            #expect(Set(workers.map(\.renderedName)) == nativeCalls)
            Attachment.record(Array(authored), named: source.lastPathComponent)
            Attachment.record(Array(module.tla.utf8), named: "\(module.name).tla")
            Attachment.record(Array(cfg.utf8), named: "\(module.name).cfg")
        }
#endif
    }

    private func checkBooleanProcedureGuard(in declaration: StructDeclSyntax) throws {
        let booleanSource = declaration.description
            .replacingOccurrences(of: "var bodyReady: Int = #anyOf(0...1)", with: "var bodyReady = true")
            .replacingOccurrences(of: "_ divisor: Int", with: "_ divisor: Bool")
            .replacingOccurrences(of: "choose(1)", with: "choose(true)")
            .replacingOccurrences(of: "bodyReady == 1", with: "bodyReady")
            .replacingOccurrences(of: "divisor > 0", with: "divisor")
            .replacingOccurrences(of: "1 / divisor", with: "1")
        let parsed = Parser.parse(source: booleanSource)
        let variant = try #require(parsed.statements.first?.item.as(StructDeclSyntax.self))
        let (compiled, source, _) = try ModelSourceCompiler.parseAndVerifyRetainingSpecification(variant, linked: LinkedDeclarations(TLAStandardLibrary.linked))
        let procedure = try #require(source.sourceAlgorithms.first?.model.procedures.first)
        let localRoots = Set(procedure.parameters.map(\.root) + procedure.locals.map(\.root))
        #expect(compiled.program.layout.variables.contains { $0.declaration.name == "bodyReady" })
        #expect(compiled.program.layout.variables.contains { localRoots.contains($0.declaration.name) })
    }

    @Test("Whole-step guards precede body evaluation and preserve every enabled branch", arguments: [0, 1])
    func guardsAlgorithmExecution(ready: Int) throws {
        var machine = try GuardedAlgorithm.Machine.makeMachine(.init(ready: ready, value: 0))
        let initial = machine.snapshot
        let successors = try machine.successors(for: .choose)
        #expect(try machine.isEnabled(.choose) == (ready == 1))
        #expect(Set(successors.map { $0.state.value }) == (ready == 1 ? [1, 2] : []))
        var context = CheckingContext(registers: try machine.initialCheckingRegisters())
        var visited: [GuardedAlgorithm.Machine.Snapshot] = []
        #expect(try machine.visitSuccessors(for: .choose, checking: &context) {
            visited.append($0.snapshot)
            return true
        } == (ready == 1))
        #expect(visited == successors.map(\.snapshot))
        #expect(throws: ready == 1 ? GeneratedMachineError.ambiguousAction : .noMatchingSuccessor) {
            try machine.step(.choose)
        }
        #expect(machine.snapshot == initial)

        let graph = try ReachabilityGraph(initialMachines: [machine], maximumStates: 5)
        #expect(Set(graph.transitions[initial, default: []].map(\.target)) == Set(successors.map(\.snapshot)))
        #expect(graph.transitions.count == (ready == 1 ? 5 : 1))
        #expect(graph.deadlockedStates == (ready == 1 ? [] : [initial]))
        for var successor in successors {
            #expect(try !successor.isEnabled(.choose))
            #expect(try successor.isEnabled(.finish))
            let state = successor.state
            try successor.step(.finish)
            #expect(successor.state == state)
            #expect(try successor.isEnabled(.Terminating))
        }
    }

    @Test("A step guard that can overflow commits when it holds and keeps the exported evaluation check")
    func guardOverflowKeepsEvaluationCheck() throws {
        var successful = try CheckedGuardOverflow.Machine.makeMachine(.init(count: 1))
        let transitionBefore = successful.state
        try successful.step(.advance)
        #expect(transitionBefore.count == 1 && successful.state.count == 0)

        let rendered = try CheckedTurn(CheckedGuardOverflow.self, in: "GuardedStepExecutionFixtures.swift")
        // TypeOK is always selected beside the evaluation check.
        #expect(Set(rendered.exported.checks.invariants.map(\.text)) == ["advance_defined", "TypeOK"])
        #expect(rendered.bundle.cfg.contains("INVARIANT advance_defined"))
        #expect(rendered.bundle.cfg.contains("INVARIANT TypeOK"))
    }
}

// An overflow in the author's guard stops the program, as it does in the app.
// Each check runs in a child process. A thrown error returns normally, so only a stop of the process fails the child.
#if os(macOS) || os(Linux)
extension GuardedStepExecutionTests {
    @Test("A step guard that overflows stops the process")
    func guardOverflowStops() async {
        await #expect(processExitsWith: .failure) {
            let machine = try? CheckedGuardOverflow.Machine.makeMachine(.init(count: Int.max))
            _ = try? machine?.successors(for: .advance)
        }
    }
}
#endif
