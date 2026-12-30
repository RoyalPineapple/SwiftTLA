import Foundation
@_spi(Checking) @testable import SwiftTLA
import Testing

struct DynamicFamilyGraphTests {
    private typealias Worker = DynamicFamilyWorker
    private typealias Root = _CheckedSubject<DynamicFamilyDesk>

    // A worker's entry records its ordered Boolean history and its resume flag.
    // Check both counters before projecting: omitting one changes enabledness.
    private func key(_ snapshot: Root) throws -> String {
        let model = try #require(snapshot.owned as? DynamicFamilyDesk)
        var parts = [model.opened ? "1" : "0"]
        for number in 1...2 {
            guard let worker = model.workers[MemberID<Worker>(number: number)] else {
                parts.append(".")
                continue
            }
            try #require(worker.position.count == 2)
            for bit in [false, true] {
                let expected: Worker.Position = worker.order.contains(bit) ? .finished : .record
                try #require(worker.position[bit] == expected)
            }
            parts.append(worker.order.map { $0 ? "T" : "F" }.joined() + (worker.resumed ? "+" : "-"))
        }
        return parts.joined(separator: ",")
    }

    @Test func checkerMatchesEveryBoundMoveOfTheTwoCopyDesk() throws {
        let starts = try Root.initialMachines(copies: ["workers": 2])
        let report = try CheckRequest<Root>("DynamicFamilyDesk", checking: [], deadlock: nil,
            starts: { _ in starts }).checkReport(maximumStates: 162)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Expected an exhaustive dynamic family search")
            return
        }
        var names: [Root.Action: String] = [.open: "Open"]
        for number in 1...2 {
            let id = MemberID<Worker>(number: number)
            names[.hire(id: id)] = "Hire(\(number))"
            names[.resume(id: id)] = "Resume(\(number))"
            for bit in [false, true] {
                names[._inside_workers(id, .record(process: bit))] = "Record(\(number),\(bit ? "TRUE" : "FALSE"))"
            }
        }
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/DynamicFamily.graph")
        let held = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
        var rows = try graph.initialStates.map(key)
        let keys = try Dictionary(uniqueKeysWithValues: graph.states.map { ($0, try key($0)) })
        // Each ID can be absent, paused at one of three histories or resumed at
        // one of five. Open is independent of both workers, even while they run.
        #expect(Set(keys.values).count == 2 * 9 * 9)
        #expect(graph.stateCount == 162 && graph.edgeCount == 702)
        for (from, edges) in graph.transitions {
            let source = try #require(keys[from])
            for edge in edges {
                let label = try #require(names[edge.action])
                let target = try #require(keys[edge.target])
                rows.append("\(source) \(label) \(target)")
            }
        }
        #expect(rows.sorted() == held.sorted())
    }

    @Test func sameTurnEditSurvivesBirthAndReusingAnIDStartsFresh() throws {
        let starts = try _CheckedSubject<DynamicFamilyLifetime>.initialMachines(copies: ["workers": 1])
        var desk = try #require(starts.first)
        let id = MemberID<Worker>(number: 1)
        for first in [false, true] {
            try desk.step(.hireResumed(id: id))
            let fresh = try #require(try desk._liveState.workers[id])
            #expect(fresh.resumed && fresh.order.isEmpty)
            #expect(fresh.position[false] == .record && fresh.position[true] == .record)
            for bit in [first, !first] { try desk.step(._inside_workers(id, .record(process: bit))) }
            #expect(try desk._liveState.workers[id]?.order == [first, !first])
            try desk.step(.remove(id: id))
            #expect(try desk._liveState.workers.isEmpty)
            #expect(try desk.isIdle)
        }
    }

    @Test func insertingACopyWithAnEmptyDomainCreatesNoBinding() throws {
        let starts = try _CheckedSubject<DynamicEmptyDesk>.initialMachines(copies: ["workers": 1])
        var desk = try #require(starts.first)
        let id = MemberID<DynamicEmptyWorker>(number: 1)
        _ = try desk.send(.hire(id: id))
        let worker = try #require(try desk._liveState.workers[id])
        #expect(worker.position.isEmpty && worker.seen.isEmpty)
        #expect(try desk.isIdle)
    }
}
