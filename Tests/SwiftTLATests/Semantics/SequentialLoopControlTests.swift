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
        let disabled = "try #when(false)"

        for captureFirst in [true, false] {
            let first = captureFirst ? assignment : disabled
            let second = captureFirst ? disabled : assignment
            // Pending returns to the same turn; completion exits it. These are the two
            // continuations of the original conditional loop.
            let source = """
                @TLAModel
                struct GuardedLoopOverflow {
                    private(set) var value = 1
                    private(set) var unread = 0

                    @TLAName("loop") @Process private static func run() async throws { try await advance() }

                    @Step private mutating func advance() throws -> Progress<Void> {
                        if value < 2 {
                            unread = 7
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
            let value = try #require(program.layout.variables.first { $0.declaration.name == "value" })
            let unread = try #require(program.layout.testVariableID(named: "unread"))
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
            let advance = try #require(program.behavior.actions.first { $0.declaration.name == "advance" })
            let histories = module.renderedModuleSource.split(separator: "\n").filter {
                $0.hasPrefix("__SwiftTLAActionFailureHistory\(advance.id.ordinal) == ")
            }
            guard captureFirst else {
                #expect(histories.isEmpty)
                continue
            }

            guard case .and(.guard_, .ifElse(_, let reached, _)) = advance.body,
                  case .define(.write(let prefix, let prefixTarget, _), _, .define(.write(let site, let siteTarget, _), _, _)) = reached else {
                Issue.record("The selected process arm lost its two scheduled writes")
                return
            }
            try #require(prefixTarget == unread && siteTarget == value.id)
            let prefixName = try #require(program.binderNames[prefix])
            let history = try #require(histories.first)
            let wireIntegers = ConfiguredInt64.isDeclared(in: module.renderedModuleSource)
            let bound = wireIntegers ? ConfiguredInt64.literal(2) : "2"
            let maximum = wireIntegers ? ConfiguredInt64.literal(Int.max) : String(Int.max)
            let seven = wireIntegers ? ConfiguredInt64.literal(7) : "7"
            let left = value.formalName
            let location = try #require(program.layout.controlLocations.first { $0.sourceName == "advance" })
            let entry = try #require(history.range(of: "\(counter.formalName) = \"\(location.formalName)\""))
            let selector = wireIntegers ? "Less(\(left), \(bound))" : "\(left) < \(bound)"
            let selected = try #require(history.range(of: selector))
            let overflow = try #require(history.range(of: "~("))
            let captured = try #require(history.range(of: "LET \(prefixName) == \(seven) IN"))
            let occurrence = try #require(history.range(of:
                "branch |-> 0, site |-> \(site.ordinal), target |-> \(value.id.ordinal), "
                    + "payload |-> <<\"integerOverflow\", \"addition\", <<\(left), \(maximum)>>>>, "
                    + "before |-> <<[binding |-> \(prefix.ordinal), "
                    + "target |-> \(unread.ordinal), value |-> \(prefixName)]>>"))
            try #require(entry.upperBound <= selected.lowerBound && selected.upperBound <= captured.lowerBound)
            #expect(captured.upperBound <= overflow.lowerBound)
            #expect(overflow.lowerBound < occurrence.lowerBound)
            let guards = String(history[entry.upperBound..<overflow.lowerBound])
            #expect(guards.components(separatedBy: " THEN ").count == 3)
            #expect(!guards.contains(" ELSE "))
        }
    }
}
