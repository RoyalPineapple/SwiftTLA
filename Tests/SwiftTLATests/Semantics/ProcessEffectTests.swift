@testable import CheckFixtures
import Foundation
@_spi(Checking) @testable import SwiftTLA
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// A step of a `@Process` requests outputs exactly like an `@Action`: the step's requests are part of the step, the
/// generated machine records them the same way, and they are delivered after the step.
struct ProcessEffectTests {
    /// The graph of a check of `machine` that reaches no failure.
    private func graph<Machine: StateMachine>(_ machine: Machine) throws -> ReachabilityGraph<Machine>? {
        let report = try machine.checkReport(properties: [], checkDeadlock: false, maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish:\n\(report)")
            return nil
        }
        return graph
    }

    @Test("A process step's requests are part of the state its step leaves, as an action's are")
    func stepRequestsAreState() throws {
        // The hand count. A state is (inbox, current, where the process stands, the requests
        // of the step that left it). `submit` runs only on an empty inbox, so the inbox holds at most one job.
        //   start ([], nil, take, none)                                                        1
        //   after submit j at take: ([j], nil, take, none)                                     2
        //   after take: ([], j, finish, none)                                                  2
        //   after submit k at finish: ([k], j, finish, none)                                   4
        //   after finish from an empty inbox: ([], nil, take, done(j))                         2
        //   after finish from a full inbox: ([k], nil, take, done(j))                          4
        // 15 states. Without the requests in the state, the last two rows would merge with the first two: 9 states.
        // Transitions: the start submits 2 jobs (2); each of the 6 states with a job in the inbox at take takes it (6);
        // ([], j, finish) submits 2 and finishes (6); ([k], j, finish) finishes (4); ([], nil, take, done(j)) submits
        // 2 jobs (4). 2 + 6 + 6 + 4 + 4 = 22.
        guard let graph = try graph(JobWorker.Machine.makeMachine()) else { return }
        #expect(graph.transitions.count == 15)
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 22)
        let machine = try JobWorker.Machine.makeMachine()
        for (_, edges) in graph.transitions {
            for edge in edges {
                let requests = try machine.describeEffects(arrivingAt: edge.target)
                if case .finish = edge.action {
                    #expect(requests.count == 1 && requests[0].contains("done"), "\(requests)")
                } else {
                    #expect(requests.isEmpty, "\(edge.action): \(requests)")
                }
            }
        }
    }

    @MainActor
    @Test("A send runs the input, then the process's turns until none can run, and the handler gets each output then")
    func handlerReceivesTheStepRequest() throws {
        var received: [(output: JobWorker.Output, current: Int)] = []
        let session = try JobWorker.Machine.makeMachine().connect { output, state in
            received.append((output: output, current: state.current))
        }
        // `submit`, then the turns `take` and `finish`; `take` cannot run again on an empty inbox.
        try session.send(.submit(job: 2))
        #expect(received.map(\.output) == [.done(job: 2)])
        // The state is the state after `finish`, the step that made the output.
        #expect(received.map(\.current) == [0])
        #expect(session.machine.state.current == 0 && session.machine.state.inbox.isEmpty)

        // The machine alone takes the same steps and returns the output.
        var machine = try JobWorker.Machine.makeMachine()
        #expect(try machine.send(.submit(job: 1)) == [.done(job: 1)])
        #expect(machine.state.inbox.isEmpty && machine.state.current == 0)
    }

    @Test("The TLA+ export assigns the requests of a process step")
    func exportAssignsTheRequests() throws {
        let sources = try ["../CheckFixtures/ProcessCopiesFixtures.swift", "ProcessEffectFixtures.swift"].map { file in
            (file: file, source: try String(contentsOf: testSourceFile(file), encoding: .utf8))
        }
        let result = Gate.check(sources: sources)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == JobWorker.Machine._modelDeclarationName })
        let text = try model.exported().tla
        let definitions = text.components(separatedBy: "\n\n")
        for (name, value) in [("submit(job)", "<<>>"), ("take", "<<>>"), ("finish", "Append(<<>>, [done |-> [job |-> current]])")] {
            let action = try #require(definitions.first { $0.hasPrefix("\(name) ==") })
            let requests = action.split(separator: "\n").filter { $0.contains("requestedEffects'") }
            #expect(requests.map { $0.trimmingCharacters(in: .whitespaces) } == ["/\\ requestedEffects' = \(value)"])
        }
    }

    @Test("A request between the steps of a process is an error")
    func rejectsRequestBetweenSteps() {
        let source = """
        @TLAModel
        struct Reporter {
            @Outputs enum Output: Hashable, Sendable { case done }

            private(set) var count = 0
            @Action mutating func bump() { count += 1 }
            @Process private static func run() async throws {
                try await step()
                outputs.done()
            }
            @Step private mutating func step() { count += 1 }
        }
        """
        let result = Gate.check(source: source, file: "Reporter.swift")
        #expect(result.diagnostics.map(\.message) == ["Request an output inside a step. Code between steps is only order."])
    }

    @Test("A member's process step makes an output, and the model's @Outputs method takes it in that step")
    func memberProcessRequestIsRouted() throws {
        #expect(Shift.Interleaving._systemInsideStepCount == 2)
        var shift = try Shift.Interleaving.makeMachine()
        // The input, then the inside steps until the shift is quiet: `start`, then `finish`, whose output the tally
        // records inside it.
        #expect(try shift.send(.assign).isEmpty)
        let model = try shift._systemModel()
        #expect(model.worker.position == .finished)
        #expect(model.tally.count == 1)
        #expect(shift.snapshot.queues.isEmpty)
    }
}
