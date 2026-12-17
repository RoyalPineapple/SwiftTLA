/// Complete outcomes for the finite scan, in the authored action and position names.
enum ContinuationFamilyExpectations {
    struct Snapshot: Hashable, Sendable {
        let count: Int
        let receipt: Int
        let finished: Bool
        let saved: Int
        let position: String
    }

    struct Edge: Hashable, Sendable {
        let source: Int
        let action: String
        let target: Int
    }

    struct Outcome: Equatable, Sendable {
        let states: [Snapshot]
        let edges: [Edge]
    }

    static func expected(_ input: ContinuationFamilyFixtures.Case) -> Outcome {
        let turns = input.pendingTurns
        // At the kth pending commit, count has reached k and saved includes
        // the sum of the newly published counts 1 through k.
        func saved(after count: Int) -> Int {
            input.initialSaved + count * (count + 1) / 2
        }
        let scan = (0...turns).map { count in
            Snapshot(count: count, receipt: 0, finished: false, saved: saved(after: count), position: "collect")
        }
        let terminalSaved = saved(after: turns)
        let receipt = terminalSaved + input.receiptOffset
        let states = scan + [
            Snapshot(count: turns, receipt: 0, finished: false, saved: terminalSaved, position: "accept"),
            Snapshot(count: turns, receipt: receipt, finished: false, saved: terminalSaved, position: "finish"),
            Snapshot(count: turns, receipt: receipt, finished: true, saved: terminalSaved, position: "Done")
        ]

        // The last collect completes, leaving its data in saved for the next turn.
        // Its snapshot changes position even though every data field is preserved.
        let collect = (0...turns).map { source in Edge(source: source, action: "collect", target: source + 1) }
        let accept = turns + 1
        let finish = turns + 2
        let done = turns + 3
        return Outcome(states: states, edges: collect + [
            Edge(source: accept, action: "accept", target: finish),
            Edge(source: finish, action: "finish", target: done),
            Edge(source: done, action: "Terminating", target: done)
        ])
    }
}
