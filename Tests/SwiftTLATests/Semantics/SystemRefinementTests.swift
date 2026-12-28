@testable import CheckFixtures
@testable import SwiftTLA
import SwiftTLACompiler
import Testing

struct SystemRefinementTests {
    @Test func anOwnedLampMovesInTheSameStepAsItsPanel() throws {
        let run = CheckRequest<DetailedPanel.Machine>("panel", checking: [.panel], deadlock: nil)
        let graph = try run.explore(maximumStates: 3)
        #expect(DetailedPanel.Machine.refinementProperties == [.panel])
        #expect(graph.transitions.count == 2)
        guard case .satisfied = graph.refinementVerdict(for: .panel) else {
            Issue.record("The abstract lamp must light with the concrete lamp")
            return
        }
    }

    @Test func aConfiguredTargetMatchesMembersByRoleInDifferentDeclarationOrders() throws {
        let run = CheckRequest<ReorderedTicks.Machine>("ticks", checking: [.counter], deadlock: nil)
        let graph = try run.explore(maximumStates: 4)
        #expect(graph.transitions.count == 3)
        guard case .satisfied = graph.refinementVerdict(for: .counter) else {
            Issue.record("Each target member must keep its own state and configuration")
            return
        }
    }

    @Test func theMappingKeepsAQueuedInputAndTheWorkersHiddenPosition() throws {
        let run = CheckRequest<DetailedDispatch.Machine>("dispatch", checking: [.Deliver], expectingViolations: [.wrong], deadlock: nil)
        let graph = try run.explore(maximumStates: 6)
        #expect(DetailedDispatch.Machine.claimSwiftNames[.Deliver] == "deliver")
        #expect(DetailedDispatch.Machine.formalPropertyNames[.Deliver] == "Deliver")
        // Idle, posted, delivered, started, finished. The last two worker turns are distinct.
        #expect(graph.transitions.count == 5)
        guard case .satisfied = graph.refinementVerdict(for: .Deliver),
              case .transition(let from, _, let to)? = graph.refinementFailures[.wrong] else {
            Issue.record("Only the mapping that forgets the posted flag should fail")
            return
        }
        #expect(from.queues.map(\.count) == [0])
        #expect(to.queues.map(\.count) == [1])
    }
}

extension SystemRefinementTests {
    @Test func eachPairedLampKeepsItsOwnQueue() throws {
        typealias Machine = PairedLamps.Machine
        let request = CheckRequest<Machine>("paired", checking: [.lighting], deadlock: nil,
            starts: { _ in .init(states: try Machine.initialMachines(copies: ["lamps": 2]), failures: []) })
        let graph = try request.explore(maximumStates: 10)
        // Each id is absent, waiting for its own delivery, or lit.
        #expect(graph.transitions.count == 9)
        guard case .satisfied = graph.refinementVerdict(for: .lighting) else {
            Issue.record("Pairing is a light request and delivery must affect the same id")
            return
        }
    }
}

extension SystemRefinementTests {
    @Test func aRenamedMemberSuppliesItsPositionAsWellAsItsVisibleState() throws {
        let request = CheckRequest<PairedJobs.Machine>("jobs", checking: [.second], deadlock: nil)
        let graph = try request.explore(maximumStates: 5)
        #expect(graph.transitions.count == 4)
        guard case .satisfied = graph.refinementVerdict(for: .second) else {
            Issue.record("The second worker can finish before the first")
            return
        }
    }
}

extension SystemRefinementTests {
    @Test func aSystemDoesNotExecuteTheProjectionPlaceholder() {
        let source = """
            @TLAModel struct Detailed {
                @Owned private(set) var worker = FiniteJob()
                @Refinement var simple: SingleJob {
                    SingleJob(worker: SwiftTLA.formalProjection(worker))
                }
            }
            """
        do {
            _ = try CompiledModel(source: source, declarationNamed: "Detailed")
            Issue.record("Expected a diagnostic before running the getter")
        } catch {
            #expect(String(describing: error).contains("pass Swift values directly"))
        }
    }
}
