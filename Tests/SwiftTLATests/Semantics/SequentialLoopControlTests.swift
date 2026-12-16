import Foundation
import SwiftParser
import SwiftBasicFormat
import SwiftSyntax
import SwiftTLACompilerSupport
import Testing
@testable import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct SequentialLoopControlTests {

    @Test("a blocked endless loop remains a deadlock without synthetic termination")
    func preservesDeadlock() throws {
        let graph = try ReachabilityGraph(initialMachines: GuardedEndlessLoop.Machine.initialMachines(), maximumStates: 4)
        #expect(graph.transitions.count == 2)
        #expect(graph.deadlockedStates.map { $0.state.value } == [1])
        #expect(try compiledFixture(GuardedEndlessLoop.self, in: "SequentialLoopControlFixtures.swift").render().tlaBundle.tla.contains("VARIABLES value\n"))
    }

    @Test("a conditional loop retains control state and normal completion")
    func preservesCompletion() throws {
        let graph = try ReachabilityGraph(initialMachines: FinishingLoop.Machine.initialMachines(), maximumStates: 4)
        #expect(graph.transitions.count == 3)
        #expect(graph.deadlockedStates.isEmpty)
        let initial = try #require(graph.initialStates.first)
        let body = try #require(graph.transitions[initial]?.first)
        #expect(body.action == .advance)
        #expect(body.target.state.value == 1)
        let exit = try #require(graph.transitions[body.target]?.first)
        #expect(exit.action == .advance)
        #expect(exit.target.state.value == body.target.state.value)
        let terminal = try #require(graph.transitions[exit.target]?.first)
        #expect(terminal.action == .Terminating)
        #expect(terminal.target == exit.target)
    }

    @Test("A disabled loop step retains only failures reached before its guard")
    func retainsOverflowBeforeDisabledGuard() throws {
        let assignment = "value += 9_223_372_036_854_775_807"
        let disabled = "require(false)"

        for captureFirst in [true, false] {
            let first = captureFirst ? assignment : disabled
            let second = captureFirst ? disabled : assignment
            // Pending returns to the same turn; completion exits it. These are the two
            // continuations of the original conditional loop.
            let source = """
                @TLAModel
                struct GuardedLoopOverflow {
                    var value = 1

                    @Process("loop") mutating func run() async { await advance() }

                    mutating func advance() -> Progress<Void> {
                        if value < 2 {
                            \(first)
                            \(second)
                            return .pending
                        } else {
                            return .completed()
                        }
                    }
                }
                """
            let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
            let macroCompilation = try ModelSourceCompiler.parseAndVerify(declaration)
            let program = macroCompilation.program
            let value = try #require(program.layout.testVariableID(named: "value"))
            let module = try program.renderModule()
            let configuration = module.configuration
            let rendered = try RenderedSpecification(_generatedModule: module.source,
                compilationIdentity: program.identity.value, declarations: configuration.declarations,
                _generatedConstants: module.constantValues, checkDeadlock: configuration.checkDeadlock,
                _generatedIntegerBitWidth: Int.bitWidth, _generatedIntrinsicInvariants: configuration.intrinsicInvariants,
                invariants: configuration.invariants, reachabilityProperties: configuration.reachabilityProperties,
                properties: configuration.properties, refinements: configuration.refinements, symmetry: configuration.symmetry,
                actions: module.renderedActions)
            // TypeOK is always selected. The overflow check and operands exist only when the addition is reached.
            #expect(rendered.intrinsicInvariantNames.contains("__SwiftTLAEvaluationOK") == captureFirst)
            let operands = module.evaluationFailureDeclarations.filter { $0.hasPrefix("__SwiftTLAOverflowOperands") }
            #expect(operands.count == (captureFirst ? 1 : 0))
            let counter = try #require(program.layout.variables.first { $0.declaration.origin == .programCounter })
            let advance = try #require(program.layout.actions.first { $0.declaration.name == "advance" })
            let regions = program[advance.id].body.orderedAlternativeFailureRegions(afterControlGuardOf: counter.id)
            if captureFirst {
                let bindings = try #require(regions.first?.bindings)
                #expect(bindings.map(\.target) == [value])
            } else {
                #expect(regions.isEmpty)
            }
        }
    }
}
