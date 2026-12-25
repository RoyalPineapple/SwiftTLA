@_spi(Checking) @testable import SwiftTLA
import Testing

/// A linked model on its actor picks as an application's run does: every run ends in a state its check reaches, and
/// the runs together reach more than one of the picked values (a run that never picked would always take the first).
@Suite("A linked model's picks stay inside its check", .timeLimit(.minutes(1)))
struct LinkedPicksStayInCheckTests {
    @Test func everyEndStateIsOneTheCheckReaches() async throws {
        let starts = try LP_Dice.Machine.initialMachines()
        let report = try CheckRequest<LP_Dice.Machine>("LP_Dice", checking: [], deadlock: nil,
            starts: { _ in .init(states: starts, failures: []) }).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("The check did not finish: \(report)")
            return
        }
        // The author's struct is the state: a run's end is compared field for field, not with the step's outputs.
        var reached = Set(graph.initialStates.map(\.state))
        graph.forEachEdge { _, _, target in reached.insert(target.state) }
        let inputs: [LP_Dice._Input] = [.roll, .clear, .roll]
        var faces: Set<Int> = []
        for _ in 0..<200 {
            let system = LinkSystem()
            let actor = LinkedActor(LP_Dice(), name: "dice", system: system)
            let app = Mailbox<LP_Dice._Input>(capacity: inputs.count, in: system)
            var woken = LinkWoken()
            for input in inputs { app.commit(input, into: &woken) }
            let away = Mailbox<LP_Dice._Said>(capacity: 4, in: system)
            await actor.connect(inboxes: [LinkInbox(app)], ports: [LinkPort(away) { $0 }])
            actor.start()
            do throws(LinkStop) {
                try await system.settle()
            } catch {
                Issue.record("The run stopped: \(error)")
                return
            }
            let end = await actor.model
            #expect(end.rolls == 2, "The run did not take every input: \(end)")
            #expect(reached.contains(LP_Dice.Machine._heldMachine(end).state), "The run ended in a state the check does not reach: \(end)")
            faces.insert(end.face)
        }
        #expect(faces.count > 1, "Every run picked the same face: \(faces)")
    }
}
