@testable import CheckFixtures
@testable import SwiftTLA
import SwiftTLACompiler
import Testing

struct SystemRefinementTests {
    @Test func anOwnedLampMovesInTheSameStepAsItsPanel() throws {
        let run = CheckRequest<_CheckedSubject<DetailedPanel>>("panel", checking: [.panel], deadlock: nil)
        let graph = try run.explore(maximumStates: 3)
        #expect(_CheckedSubject<DetailedPanel>.refinementProperties == [.panel])
        #expect(graph.transitions.count == 2)
        guard case .satisfied = graph.refinementVerdict(for: .panel) else {
            Issue.record("The abstract lamp must light with the concrete lamp")
            return
        }
    }

    @Test func aConfiguredTargetMatchesMembersByRoleInDifferentDeclarationOrders() throws {
        let run = CheckRequest<_CheckedSubject<ReorderedTicks>>("ticks", checking: [.counter], deadlock: nil)
        let graph = try run.explore(maximumStates: 4)
        #expect(graph.transitions.count == 3)
        guard case .satisfied = graph.refinementVerdict(for: .counter) else {
            Issue.record("Each target member must keep its own state and configuration")
            return
        }
    }

    @Test func aReorderedMemberMustMatchTheAbstractConfiguration() throws {
        typealias Machine = _CheckedSubject<ReorderedTicks>
        // Every public value and tick matches. Only the tally's setting differs from the target's 2.
        let model = ReorderedTicks(tally: TickTally(cap: 3), ticker: TickSource(limit: 2))
        let start = try Machine(configuredWith: .init())._systemStored(model)
        let run = CheckRequest<Machine>("ticks", checking: [], deadlock: nil, starts: { _ in [start] })
        var graph = try run.explore(maximumStates: 4)
        try #require(graph.states.count == 3)
        #expect(throws: ExplorationError.configurationMismatch) {
            _ = try start.refinementFailures(in: &graph, checking: [.counter])
        }
    }

    @Test func theMappingKeepsAQueuedInputAndTheWorkersHiddenPosition() throws {
        let run = CheckRequest<_CheckedSubject<DetailedDispatch>>("dispatch", checking: [.Deliver], expectingViolations: [.wrong], deadlock: nil)
        let graph = try run.explore(maximumStates: 6)
        #expect(_CheckedSubject<DetailedDispatch>.claimSwiftNames[.Deliver] == "deliver")
        #expect(_CheckedSubject<DetailedDispatch>.formalPropertyNames[.Deliver] == "Deliver")
        // Idle, posted, delivered, started, finished. The last two worker turns are distinct.
        #expect(graph.transitions.count == 5)
        guard case .satisfied = graph.refinementVerdict(for: .Deliver),
              case .transition(let from, _, let to)? = graph.refinementFailures[.wrong] else {
            Issue.record("Only the mapping that forgets the posted flag should fail")
            return
        }
        #expect(from.queues.map(\.pending.count) == [0])
        #expect(to.queues.map(\.pending.count) == [1])
    }
}

extension SystemRefinementTests {
    @Test func eachPairedLampKeepsItsOwnQueue() throws {
        typealias Machine = _CheckedSubject<PairedLamps>
        let request = CheckRequest<Machine>("paired", checking: [.lighting], deadlock: nil,
            starts: { _ in try Machine.initialMachines(copies: ["lamps": 2]) })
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
        let request = CheckRequest<_CheckedSubject<PairedJobs>>("jobs", checking: [.second], deadlock: nil)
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
