import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct CheckingEffectsTests {
    @Test("Generated checking registers preserve reached writes, branch order and the required run context")
    func generatedCheckingRegisterExecution() throws {
        let ordered = try CheckingEffectsFixture.ordered.compile()
        let branches = try CheckingEffectsFixture.branches.compile()
        let source = try [ordered, branches].map { compiled in
            let members = try SwiftBackend.members(for: compiled).map(\.description).joined(separator: "\n")
            return "enum \(compiled.surface.typeName) {\n\(members)\n}"
        }.joined(separator: "\n\n")
        let client = """
            import SwiftTLA

            @main struct Client {
                static func main() throws {
                    let machine = try OrderedCheckingEffects.Machine.makeMachine()
                    var context = CheckingContext(registers: try machine.initialCheckingRegisters())
                    try context.advanceLevel()
                    let successors = try machine.successors(checking: &context)
                    precondition(successors.count == 1)
                    precondition(successors.first?.machine.state.value == 12)
                    precondition(context.registers.visits == 12)
                    precondition(context.registers.observedLevel == 1)
                    precondition(machine.state.value == 0)
                    let initial = try machine.initialCheckingRegisters()
                    precondition(initial.visits == 0)
                    try context.advanceLevel()
                    let next = try machine.successors(checking: &context)
                    precondition(next.first?.machine.state.value == 1212)
                    precondition(context.registers.observedLevel == 2)

                    let branched = try BranchCheckingEffects.Machine.makeMachine()
                    var branchContext = CheckingContext(registers: try branched.initialCheckingRegisters())
                    let reached = try branched.successors(checking: &branchContext)
                    precondition(reached.map { $0.machine.state.left } == [3])
                    precondition(reached.map { $0.machine.state.right } == [2])
                    precondition(branchContext.registers.visits == 1432)

                    do {
                        _ = try machine.successors()
                        preconditionFailure("Checking requires its run context")
                    } catch NativeMachineEvaluationError.checkingContextRequired {}
                    var direct = machine
                    do {
                        try _visitNativeInitialBranch {
                            try direct.send(.advance)
                        } onEvaluationFailure: { _ in
                            preconditionFailure("A missing checking context became a completed model failure")
                        }
                        preconditionFailure("Public send accepted without a checking context")
                    } catch NativeMachineEvaluationError.checkingContextRequired {}
                    precondition(direct.state == machine.state)
                }
            }
            """
        let result = try runExternalGeneratedConsumer(files: [("CheckingFixtures.swift", "import SwiftTLA\n" + source),
            ("Client.swift", client)], packageInternal: true)
        #expect(result.status == 0, "\(result.output)")
    }

    @Test("A shared register guard captures both bindings of each branch")
    func readsTheSelectedBranchBindings() throws {
        let compiled = try CheckingEffectsFixture.branches.compile()
        let program = compiled.program
        var emitter = SwiftEmitter(model: compiled)
        let output = try emitter.machineMembers().map(\.description).joined(separator: "\n")
        let action = try #require(program.behavior.actions.first)
        let plan = try #require(action.guardOutlining)
        #expect(plan.definitions.count == 1)
        #expect(Set(plan.calls.values.map(\.arguments)).count == 2)
        let tla = try program.renderModule().renderedModuleSource
        let definition = try #require(tla.split(separator: "\n").first { $0.hasPrefix("LOCAL __SwiftTLACheckingGuard") })
        #expect(definition.contains("TLCSet(0,"))
        let name = String(definition.dropFirst("LOCAL ".count).prefix { $0 != "(" })
        let transition = try #require(tla.split(separator: "\n").first { $0.hasPrefix("advance == ") })
        for call in plan.calls.values {
            let arguments = try call.arguments.map { try #require(program.binderNames[$0]) }
            #expect(transition.contains("\(name)(\(arguments.joined(separator: ", ")))"))
        }
        #expect(output.components(separatedBy: "._assignCheckingRegister(value, at: \\.visits)").count - 1 == 1)
    }

    @Test("The same checked register identities render as TLC get and set operations")
    func exportsRegisterOperations() throws {
        let program = try CheckingEffectsFixture.ordered.compile().program
        let module = try program.renderModule().renderedModuleSource
        #expect(module.contains("TLCGet(0)"))
        #expect(module.contains("TLCSet(0,"))
        #expect(module.contains("TLCGet(\"level\")"))
        #expect(program.layout.variables.map { $0.declaration.name } == ["value"])
    }
}
