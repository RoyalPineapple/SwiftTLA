import Foundation
import Testing
import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport
@testable import SwiftTLA
@testable import SwiftTLANativeCompiler

struct CollectionCheckingTests {
    @Test("Send preserves the first failure and rolls back an earlier collection write")
    func sendFailureOrder() throws {
        for divisor in 0...1 {
            var machine = try OrderedCollectionCommitFailure.Machine.makeMachine(configuration: .init(start: divisor))
            let prior = machine.snapshot
            let reason: NativeMachineEvaluationError = divisor == 0
                ? .divisionByZero : .integerOverflow(.addition, operands: [Int.max, 1])
            for action in [OrderedCollectionCommitFailure.Action.advance, .replace] {
                var checking = CheckingContext(registers: try machine.initialCheckingRegisters())
                #expect(throws: reason) {
                    try machine.visitSuccessors(for: action, checking: &checking) { _ in
                        Issue.record("A failed write delivered a successor")
                        return true
                    }
                }
                #expect(throws: reason) { try machine.send(action) }
                #expect(machine.snapshot == prior)
            }
        }
    }

    @Test("independent set steps preserve the complete generated graph")
    func checksSetSteps() throws {
        let graph = try ReachabilityGraph(initialMachines: SetStepMachine.Machine.initialMachines(), maximumStates: 10)
        #expect(graph.initialStates.count == 1)
        #expect(Set(graph.transitions.keys.map(\.state.seen)) == [Set<Int>(), Set<Int>([1])])
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 3)
        #expect(graph.safetyViolations.isEmpty)
        let empty = try #require(graph.transitions.first { $0.key.state.seen.isEmpty }?.value)
        #expect(empty.count == 1)
        #expect(empty.contains { $0.action == .add && $0.target.state.seen == Set([1]) })
        let occupied = try #require(graph.transitions.first { $0.key.state.seen == Set([1]) }?.value)
        #expect(occupied.count == 2)
        #expect(occupied.contains { $0.action == .add && $0.target.state.seen == Set([1]) })
        #expect(occupied.contains { $0.action == .remove && $0.target.state.seen.isEmpty })
        let tla = try compiledFixture(SetStepMachine.self, in: "CollectionCheckingFixtures.swift").render().tlaBundle.tla
        #expect(tla.contains("(seen \\cup {1})"))
        #expect(!tla.contains("VARIABLES pc"))
    }

    @Test("bounded array append has exactly one unfinished deadlock")
    func checksArraySteps() throws {
        let graph = try ReachabilityGraph(initialMachines: ArrayStepMachine.Machine.initialMachines(), maximumStates: 10)
        #expect(graph.initialStates.count == 1)
        #expect(Set(graph.initialStates.map(\.state.values)) == [[]])
        #expect(Set(graph.transitions.keys.map(\.state.values)) == [[], [1], [1, 1]])
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 2)
        #expect(Set(graph.deadlockedStates.map(\.state.values)) == [[1, 1]])
        #expect(graph.safetyViolations.count == 1)
        #expect(graph.safetyViolations.first?.key.state.values == [1, 1])
        #expect(graph.safetyViolations.first?.value == [.deadlock])
        for (source, target) in [([Int](), [1]), ([1], [1, 1])] {
            let outgoing = try #require(graph.transitions.first { $0.key.state.values == source }?.value)
            #expect(outgoing.count == 1)
            #expect(outgoing.contains { $0.action == .append && $0.target.state.values == target })
        }
        var committed = try ArrayStepMachine.Machine.makeMachine()
        var checking = CheckingContext(registers: try committed.initialCheckingRegisters())
        for expected in [[1], [1, 1]] {
            checking.startRecordingBranchYields()
            var reached: [ArrayStepMachine.Machine.Snapshot] = []
            #expect(try committed.visitSuccessors(for: .append, checking: &checking) {
                reached.append($0.snapshot)
                return true
            })
            #expect(checking.finishRecordingBranchYields() == [.init(arm: nil, retained: true)])
            try committed.send(.append)
            #expect(reached == [committed.snapshot])
            #expect(committed.snapshot.state.values == expected)
        }
        let full = committed.snapshot
        checking.startRecordingBranchYields()
        #expect(try !committed.visitSuccessors(for: .append, checking: &checking) { _ in
            Issue.record("A full collection should leave no successor")
            return true
        })
        #expect(checking.finishRecordingBranchYields().isEmpty)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try committed.send(.append) }
        #expect(committed.snapshot == full)
        let compilation = try syntaxSpecification(ArrayStepMachine.self, in: "CollectionCheckingFixtures.swift")
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let model = try MacroCompilation(typeName: "ArrayStepMachine", program: program)
        var emitter = NativeSwiftEmitter(model: model)
        let members = try emitter.machineMembers()
        let action = try #require(program.behavior.actions.first)
        let field = try #require(model.api.variables.first)
        let helper = try #require(members.first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_commit\(action.id.ordinal)"
        })
        let send = try #require(members.first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "send"
        })
        let mutation = try #require(try emitter.actionImplementation(action, configurationParameters: "").mutation)
        var route: NativeCollectionCommitRoute = ("append", action, mutation, helper)
        let fields = [(field.id, field.argumentLabel, field.swiftIdentifier)]
        try verifyGeneratedCommitOutput(send, routes: [route], configurationArguments: "",
            publicFields: fields, hiddenSlots: [])
        let mutations = [
            (#"guard [^\n]+ else\s*\{\s*return nil\s*\}"#, "", "native.action.guard."),
            ("< 2", "< 3", "native.action.guard."),
            ("IntegerLiteralType = 1", "IntegerLiteralType = 2", "native.action.binding."),
            (#"_buffer\.append\(_element\)"#, "", "native.action.commit")
        ]
        for (pattern, replacement, path) in mutations {
            let changed = helper.description.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
            try #require(changed != helper.description)
            route.helper = try #require(Parser.parse(source: changed).statements.first?.item.as(DeclSyntax.self))
            do {
                try verifyGeneratedCommitOutput(send, routes: [route], configurationArguments: "",
                    publicFields: fields, hiddenSlots: [])
                Issue.record("Accepted a corrupted collection commit at \(path)")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path.hasPrefix(path))
            }
        }
        let tla = try compiledFixture(ArrayStepMachine.self, in: "CollectionCheckingFixtures.swift").render().tlaBundle.tla
        let proofInput = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../../Verification/Semantics/ArrayStepMachine.tla")
            .standardizedFileURL
        #expect(tla == (try String(contentsOf: proofInput, encoding: .utf8)))
    }

    @Test("sequence concatenation preserves order, repeated values, and complete states")
    func checksSequenceConcatenation() throws {
        let graph = try ReachabilityGraph(
            initialMachines: SequenceConcatenationMachine.Machine.initialMachines(), maximumStates: 10)
        #expect(graph.initialStates.count == 1)
        #expect(Set(graph.transitions.keys.map(\.state.front)) == [[1], [1, 2, 2]])
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 1)
        #expect(Set(graph.deadlockedStates.map(\.state.front)) == [[1, 2, 2]])
        #expect(graph.safetyViolations.count == 1)
        #expect(graph.safetyViolations.first?.value == [.deadlock])
        for state in graph.transitions.keys { #expect(state.state.back == [2, 2]) }
        let outgoing = try #require(graph.transitions.first { $0.key.state.front == [1] }?.value)
        #expect(outgoing.count == 1)
        #expect(outgoing.contains {
            $0.action == .combine && $0.target.state.front == [1, 2, 2]
                && $0.target.state.back == [2, 2]
        })
        let tla = try compiledFixture(SequenceConcatenationMachine.self, in: "CollectionCheckingFixtures.swift").render().tlaBundle.tla
        let proofInput = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../../Verification/Semantics/SequenceConcatenationMachine.tla")
            .standardizedFileURL
        #expect(tla == (try String(contentsOf: proofInput, encoding: .utf8)))
    }

    @Test("sequence concatenation retains successes and first operand failures")
    func checksFallibleSequenceConcatenation() throws {
        let machines = try FallibleSequenceConcatenationMachine.Machine.initialMachines()
        #expect(machines.count == 4)
        for machine in machines {
            switch (machine.state.frontLength, machine.state.backLength) {
            case (1, 2):
                let successor = try #require(machine.successors(for: .combine).first)
                #expect(successor.state.front == [1, 2, 2])
                #expect(successor.state.back == [2, 2])
                #expect(successor.state.frontLength == 1 && successor.state.backLength == 2)
            case (1, 3):
                #expect(throws: NativeMachineEvaluationError.indexOutOfBounds(index: 3, count: 2)) {
                    try machine.successors(for: .combine)
                }
            case (2, 2), (2, 3):
                #expect(throws: NativeMachineEvaluationError.indexOutOfBounds(index: 2, count: 1)) {
                    try machine.successors(for: .combine)
                }
            default:
                Issue.record("Unexpected initial sequence-length pair")
            }
        }
        let tla = try compiledFixture(FallibleSequenceConcatenationMachine.self, in: "CollectionCheckingFixtures.swift").render().tlaBundle.tla
        let proofInput = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../../Verification/Semantics/FallibleSequenceConcatenationMachine.tla")
            .standardizedFileURL
        let expected = try String(contentsOf: proofInput, encoding: .utf8)
        #expect(tla == expected, "Generated TLA:\n\(tla)")
    }

    @Test("sequence append preserves the failure of its prefix operand")
    func checksFallibleSequenceAppend() throws {
        let machines = try FallibleSequenceAppendMachine.Machine.initialMachines()
        #expect(machines.count == 2)
        for machine in machines {
            #expect(machine.state.values == [1])
            switch machine.state.length {
            case 1:
                let successors = try machine.successors(for: .append)
                #expect(successors.count == 1)
                let successor = try #require(successors.first)
                #expect(successor.state.values == [1, 3])
                #expect(successor.state.length == 1)
            case 2:
                #expect(throws: NativeMachineEvaluationError.indexOutOfBounds(index: 2, count: 1)) {
                    try machine.successors(for: .append)
                }
            default:
                Issue.record("Unexpected initial prefix length")
            }
        }
        let tla = try compiledFixture(FallibleSequenceAppendMachine.self, in: "CollectionCheckingFixtures.swift").render().tlaBundle.tla
        let proofInput = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../../Verification/Semantics/FallibleSequenceAppendMachine.tla")
            .standardizedFileURL
        let expected = try String(contentsOf: proofInput, encoding: .utf8)
        #expect(tla == expected, "Generated TLA:\n\(tla)")
    }

    @Test("sequence length preserves failure from its sequence operand")
    func checksFallibleSequenceLength() throws {
        let machines = try FallibleSequenceLengthMachine.Machine.initialMachines()
        #expect(machines.count == 2)
        for machine in machines {
            #expect(machine.state.values == [1])
            #expect(machine.state.result == 0)
            switch machine.state.length {
            case 1:
                let successors = try machine.successors(for: .measure)
                #expect(successors.count == 1)
                let successor = try #require(successors.first)
                #expect(successor.state.result == 1)
                #expect(successor.state.values == [1] && successor.state.length == 1)
            case 2:
                #expect(throws: NativeMachineEvaluationError.indexOutOfBounds(index: 2, count: 1)) {
                    try machine.successors(for: .measure)
                }
            default:
                Issue.record("Unexpected initial prefix length")
            }
        }
        let tla = try compiledFixture(FallibleSequenceLengthMachine.self, in: "CollectionCheckingFixtures.swift").render().tlaBundle.tla
        let proofInput = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../../Verification/Semantics/FallibleSequenceLengthMachine.tla")
            .standardizedFileURL
        let expected = try String(contentsOf: proofInput, encoding: .utf8)
        #expect(tla == expected, "Generated TLA:\n\(tla)")
    }

    @Test("head preserves ordered failures from its prefix operand")
    func checksFallibleSequenceHead() throws {
        let machines = try FallibleSequenceHeadMachine.Machine.initialMachines()
        #expect(machines.count == 3)
        for machine in machines {
            #expect(machine.state.values == [1] && machine.state.result == 0)
            switch machine.state.length {
            case 0:
                #expect(throws: NativeMachineEvaluationError.emptySequence) {
                    try machine.successors(for: .readHead)
                }
            case 1:
                let successor = try #require(try machine.successors(for: .readHead).first)
                #expect(successor.state.result == 1)
                #expect(successor.state.values == [1] && successor.state.length == 1)
            case 2:
                #expect(throws: NativeMachineEvaluationError.indexOutOfBounds(index: 2, count: 1)) {
                    try machine.successors(for: .readHead)
                }
            default:
                Issue.record("Unexpected initial prefix length")
            }
        }
        let tla = try compiledFixture(FallibleSequenceHeadMachine.self, in: "CollectionCheckingFixtures.swift").render().tlaBundle.tla
        let proofInput = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../../Verification/Semantics/FallibleSequenceHeadMachine.tla")
            .standardizedFileURL
        let expected = try String(contentsOf: proofInput, encoding: .utf8)
        #expect(tla == expected, "Generated TLA:\n\(tla)")
    }

    @Test("finite initial domain retains both states and an unfinished deadlock")
    func checksFiniteInitialStates() throws {
        let graph = try ReachabilityGraph(initialMachines: FiniteInitialStepMachine.Machine.initialMachines(), maximumStates: 10)
        #expect(Set(graph.initialStates.map(\.state.phase)) == [1, 2])
        #expect(Set(graph.transitions.keys.map(\.state.phase)) == [1, 2])
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 1)
        #expect(Set(graph.deadlockedStates.map(\.state.phase)) == [2])
        #expect(graph.safetyViolations.count == 1)
        #expect(graph.safetyViolations.first?.key.state.phase == 2)
        #expect(graph.safetyViolations.first?.value == [.deadlock])
        let outgoing = try #require(graph.transitions.first { $0.key.state.phase == 1 }?.value)
        #expect(outgoing.count == 1)
        #expect(outgoing.contains { $0.action == .prepare && $0.target.state.phase == 2 })
    }
}
