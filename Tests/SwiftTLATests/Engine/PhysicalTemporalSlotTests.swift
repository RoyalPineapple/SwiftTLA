@_spi(Checking) @testable import SwiftTLA
import Testing

struct PhysicalTemporalSlotTests {
    /// Physical slots 2 and 3 have equal labels, endpoints and ordering rank. The
    /// second occurrence is real even when the first is a VIEW redirect.
    private func retained(_ redirects: Set<Int>) -> TemporalGraphAdapter<Int, Int, Int> {
        .init(graph: .init(count: 2, offsets: [0, 4, 5], targets: [2, 2, 2, 2, 2], initial: [1]),
              actions: [9, 3, 3, 7, 5], redirects: redirects, fairness: [],
              takes: { _, _, _ in false }, actionOrder: { $0 < $1 })
    }

    @Test("The shortest physical prefix ignores redirects, ranks equal slots stably, and never renumbers",
          arguments: [1, 2])
    func repeatedLabel(_ chosen: Int) throws {
        let adapter = retained(chosen == 1 ? [] : [1])
        let answer = try adapter.evaluate(.always { $0 == $1 }, initialStates: [0],
                                          checkSafetyPrefixes: true, renderScope: { String($0) })
        #expect(answer.report.reason == .violatingSafetyPrefix)
        #expect(answer.report.safetyPrefix?.states == [0, 1])
        #expect(answer.report.safetyPrefix?.actions == [3])
        #expect(answer.trace == SwiftTLA.Trace(path: [1, 2], loop: [], edges: [chosen + 1]))
    }

    @Test("No redirect can satisfy a concrete observation or provide a path")
    func allProjected() throws {
        let adapter = retained([0, 1, 2, 3])
        let answer = try adapter.evaluate(.always { before, after in
            if before != after { Issue.record("Read a projected arrival as a real move") }
            return before == after
        }, initialStates: [0], checkSafetyPrefixes: true, renderScope: { String($0) })
        #expect(answer.report.status == .satisfied)
        #expect(answer.trace.path.isEmpty && answer.trace.loop.isEmpty && answer.trace.edges.isEmpty)
    }

    @Test("A fair cycle retains its physical loop slot; only the implicit alternative has ordinal zero")
    func cycle() throws {
        let graph = SwiftTLA.StateGraph(count: 1, offsets: [0, 3], targets: [1, 1, 1], initial: [1])
        let labels = [8, 2, 2]
        let adapter = TemporalGraphAdapter<Int, Int, Int>(
            graph: graph, actions: labels, redirects: [1], fairness: [(2, false)],
            takes: { slot, _, scope in labels[slot] == scope }, actionOrder: { $0 < $1 },
            enabledness: { scope, state in scope == 2 && state == 0 })
        let answer = try adapter.evaluate(.eventually { _, _ in false }, initialStates: [0], renderScope: { String($0) })
        #expect(answer.report.status == .violated)
        #expect(answer.report.witness?.cycleActions == [2])
        #expect(answer.trace == SwiftTLA.Trace(path: [1], loop: [1], edges: [3]))
        let idle = try retained([0, 1, 2, 3]).evaluate(.eventually { _, _ in false }, initialStates: [0],
                                                       renderScope: { String($0) })
        #expect(idle.trace == SwiftTLA.Trace(path: [1], loop: [1], edges: [0]))
    }

    /// ReplySlots.tla. A(false) at 1 and 5, A(true) at 2, B(false) at 3
    /// and unrelated work at 4. Every legal A response fulfills A alone.
    @Test("An independent reply must appear in the fair cycle, including duplicate silent choices")
    func independentReplies() throws {
        let graph = SwiftTLA.StateGraph(count: 2, offsets: [0, 5, 5], targets: [1, 2, 1, 1, 1], initial: [1])
        let actions = [1, 1, 2, 3, 1]
        for omitted in [Set<Int>(), [0], [4], [0, 4], [2], [0, 1, 4]] {
            let judge = TemporalGraphAdapter<Int, Int, Int>(
                graph: graph, actions: actions, redirects: omitted, fairness: [(1, false), (2, false)],
                takes: { slot, _, scope in actions[slot] == scope }, actionOrder: { $0 < $1 },
                enabledness: { _, state in state == 0 })
            let answer = try judge.evaluate(.eventually { value, _ in value == 1 },
                                            initialStates: [0], renderScope: { String($0) })
            if omitted.contains(1) {
                #expect(answer.report.status == .vacuous)
                #expect(answer.report.reason == .noFairBehavior)
            } else if omitted.contains(2) || omitted.isSuperset(of: [0, 4]) {
                #expect(answer.report.status == .satisfied)
            } else {
                #expect(answer.report.status == .violated)
                #expect(answer.trace.path == [1])
                #expect(answer.trace.loop == [1, 1])
                #expect(answer.trace.edges.sorted() == [3, omitted.contains(0) ? 5 : 1].sorted())
            }
        }
    }
}
