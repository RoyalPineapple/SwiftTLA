import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLAPlugin
@testable import SwiftTLANativeCompiler

struct CheckingEffectsTests {
    @Test("Writes survive rejected candidates and later candidates see them")
    func preservesImmediateWrites() throws {
        let machine = try OrderedCheckingEffects.makeMachine()
        var context = CheckingContext(registers: try machine.initialCheckingRegisters())
        try context.advanceLevel()
        let successors = try machine.successors(checking: &context)
        #expect(successors.count == 1)
        #expect(successors.first?.machine.state.value == 12)
        #expect(context.registers.visits == 12)
        #expect(context.registers.observedLevel == 1)
        #expect(machine.state.value == 0)
        #expect(try machine.initialCheckingRegisters().visits == 0)
        try context.advanceLevel()
        #expect(try machine.successors(checking: &context).first?.machine.state.value == 1212)
        #expect(context.registers.observedLevel == 2)
    }

    @Test("A shared register guard reads both bindings of each branch, including a rejected branch")
    func readsTheSelectedBranchBindings() throws {
        let machine = try BranchCheckingEffects.makeMachine()
        var context = CheckingContext(registers: try machine.initialCheckingRegisters())
        let successors = try machine.successors(checking: &context)
        #expect(successors.map { $0.machine.state.left } == [3])
        #expect(successors.map { $0.machine.state.right } == [2])
        #expect(context.registers.visits == 1432)

        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: BranchCheckingEffects.spec.compile()))
        var emitter = NativeSwiftEmitter(model: try MacroCompilation(typeName: "BranchCheckingEffects", program: program))
        let output = try emitter.machineMembers().map(\.description).joined(separator: "\n")
        #expect(output.components(separatedBy: ".registers.visits =").count - 1 == 1)
    }

    @Test("Context-free execution cannot silently reset checking registers")
    func requiresRunContext() throws {
        let machine = try OrderedCheckingEffects.makeMachine()
        #expect(throws: NativeMachineEvaluationError.checkingContextRequired) { try machine.successors() }
        var direct = machine
        #expect(throws: NativeMachineEvaluationError.checkingContextRequired) {
            try _visitNativeInitialBranch {
                try direct.send(.advance)
            } onEvaluationFailure: { _ in
                Issue.record("A missing checking context became a completed model failure")
            }
        }
        #expect(direct.state == machine.state)
    }

    @Test("The same checked register identities render as TLC get and set operations")
    func exportsRegisterOperations() throws {
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: OrderedCheckingEffects.spec.compile()))
        let module = try program.renderModule().renderedModuleSource
        #expect(module.contains("TLCGet(0)"))
        #expect(module.contains("TLCSet(0,"))
        #expect(module.contains("TLCGet(\"level\")"))
        #expect(program.layout.variables.map { $0.declaration.name } == ["value"])
    }
}
