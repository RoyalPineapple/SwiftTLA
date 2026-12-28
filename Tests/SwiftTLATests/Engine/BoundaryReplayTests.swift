@_spi(Checking) @testable import SwiftTLA
import Testing

struct BoundaryReplayTests {
    private enum Probe: Error, Equatable { case rendered, wrongArm }

    @Test("Skipped arms, an answered root, an unreachable trigger and later siblings stay lazy")
    func lazyPredicates() throws {
        let judge = TemporalGraphAdapter<Int, Int, Int>(
            states: [1, 2, 3], transitions: [1: [.init(source: 1, action: 1, target: 2)]],
            fairness: [], matches: { $0 == $1 }, actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
        let trap: @Sendable (Int, Int) throws -> Bool = { _, _ in throw Probe.wrongArm }
        let answer = try judge.analyze(.all([
            .conditional({ before, _ in before == 1 },
                         then: .eventuallyIfEver(trap, { state, _ in
                             if state == 3 { throw Probe.wrongArm }
                             return state == 1
                         }), else: .always(trap)),
            .always { source, target in
                if source != target { throw Probe.wrongArm }
                return false
            }, .eventually(trap)
        ]), initialStates: [1], checkSafetyPrefixes: true, renderScope: String.init)
        #expect(answer.status == .violated)
        #expect(answer.conjunct == 1)
        #expect(answer.safetyPrefix?.states == [1])
    }

    @Test("An evaluated child's scope can throw, while the other arm is skipped")
    func childDiagnostic() throws {
        let judge = TemporalGraphAdapter<Int, Int, Int>(
            states: [1], transitions: [:], fairness: [(1, false)], matches: { $0 == $1 },
            actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
        #expect(throws: Probe.rendered) {
            try judge.analyze(.all([.conditional({ _, _ in true },
                then: .eventually { _, _ in true }, else: .always { _, _ in throw Probe.wrongArm })]),
                initialStates: [1], renderScope: { _ in throw Probe.rendered })
        }
    }

    @Test("A failing implicit stutter must be replayable by the holder", arguments: [false, true])
    func implicitAlways(forceExit: Bool) throws {
        let judge = TemporalGraphAdapter<Int, Int, Int>(
            states: forceExit ? [1, 2] : [1],
            transitions: forceExit ? [1: [.init(source: 1, action: 1, target: 2)]] : [:],
            fairness: forceExit ? [(1, false)] : [],
            matches: { $0 == $1 }, actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
        let answer = try judge.analyze(.conditional({ _, _ in true },
            then: .always { source, target in source != 1 || target != 1 },
            else: .all([])), initialStates: [1], checkSafetyPrefixes: true, renderScope: String.init)
        #expect(answer.status == .violated)
        let witness = try #require(answer.witness)
        #expect(witness.prefix == (forceExit ? [1, 1, 2] : [1, 1]))
        #expect(witness.prefixActions == (forceExit ? [nil, 1] : [nil]))
        #expect(witness.cycleActions == [nil])
        #expect(witness.cycle == (forceExit ? [2, 2] : [1, 1]))
    }

    @Test("Row owner must agree with the source used by the fairness bitmap")
    func wrongSource() throws {
        let judge = TemporalGraphAdapter<Int, Int, Int>(
            states: [1, 2], transitions: [1: [.init(source: 2, action: 1, target: 2)]],
            fairness: [(1, false)], matches: { $0 == $1 },
            actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
        let answer = try judge.analyze(.eventually { source, _ in source == 2 },
                                       initialStates: [1], renderScope: String.init)
        #expect(answer.reason == .invalidGraphTopology)
    }
}
