import Foundation
import SwiftParser
import SwiftBasicFormat
import SwiftSyntax
import SwiftTLACompilerSupport
import Testing
@testable import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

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
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("SequentialLoopControlFixtures.swift")
        let source = try String(contentsOf: fixture, encoding: .utf8)
        let loop = "While(Action.advance, state.value < 1) {\n                    Assign(state.value, to: state.value + 1)"
        try #require(source.components(separatedBy: loop).count == 2)
        let assignment = "Assign(state.value, to: state.value + 9_223_372_036_854_775_807)"
        let disabled = "Guard(false)"

        for captureFirst in [true, false] {
            let first = captureFirst ? assignment : disabled
            let second = captureFirst ? disabled : assignment
            let variant = source.replacingOccurrences(of: loop, with: """
                While(Action.advance, state.value < 2) {
                    Assign(state.value, to: state.value)
                    \(first)
                    \(second)
                """)
            try #require(variant != source)
            let declaration = try #require(Parser.parse(source: variant).statements.compactMap {
                $0.item.as(EnumDeclSyntax.self)
            }.first { $0.name.text == "FinishingLoop" })
            let spec = try parsedAuthoredStateSpec(declaration)
            let compilation = try spec.compile()

            let runtime = CompiledRuntime(compilation: compilation)
            let advance = try #require(compilation.layout.testActionID(named: "advance"))
            let zero = try #require(try runtime.initialStates().first)
            let value = try #require(compilation.layout.testVariableID(named: "value"))
            let one = try zero.updating(value, to: .integer(1))
            #expect(try runtime.successors(for: advance, from: zero).isEmpty)
            if captureFirst {
                #expect(throws: EvalError.integerOverflow(.addition, operands: [1, Int.max])) {
                    try runtime.successors(for: advance, from: one)
                }
            } else {
                #expect(try runtime.successors(for: advance, from: one).isEmpty)
            }

            let macroCompilation = try TLASpecVerifier.parseAndVerify(declaration)
            let program = macroCompilation.program
            let module = try program.renderModule()
            let configuration = module.configuration
            let rendered = try RenderedSpecification(_generatedModule: module.moduleName, source: module.renderedModuleSource,
                compilationIdentity: program.identity.value, declarations: configuration.declarations,
                _generatedConstants: module.constantValues, checkDeadlock: configuration.checkDeadlock,
                _generatedIntegerBitWidth: Int.bitWidth, _generatedIntrinsicInvariants: configuration.intrinsicInvariants,
                invariants: configuration.invariants, reachabilityProperties: configuration.reachabilityProperties,
                properties: configuration.properties, refinements: configuration.refinements, symmetry: configuration.symmetry,
                actions: module.renderedActions)
            #expect(rendered.intrinsicInvariantNames.isEmpty == !captureFirst)
            let counter = try #require(program.layout.variables.first { $0.declaration.origin == .programCounter })
            let regions = program[program.layout.actions[0].id].body.orderedAlternativeFailureRegions(afterControlGuardOf: counter.id)
            if captureFirst {
                let bindings = try #require(regions.first?.bindings)
                #expect(bindings.map(\.target) == [value, value])
                #expect(Set(bindings.map(\.binder)).count == 2)
            } else {
                #expect(regions.isEmpty)
            }
        }
    }
}
