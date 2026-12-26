@testable import SwiftTLA
import Testing

struct CurrentInputTests {
    /// Only take(0) is enabled at the start. Only take(1) can reach the last state.
    private func reachesTwo(_ side: CompositionSide) throws {
        let start = try #require(side.starts.first)
        let first = try #require(try side.moves(from: start).first?.to)
        let second = try #require(try side.moves(from: first).first?.to)
        #expect(second != first && second != start)
        #expect(try side.moves(from: second).isEmpty)
    }

    @Test func single() throws {
        let start = try GrowingInput.Machine.initialMachines()
        let side = try #require(try CompositionSide.single(start, checkDeadlock: false))
        try reachesTwo(side)
    }

    @Test func holder() throws {
        let start = try GrowingHolder.Machine.initialMachines()
        let side = try #require(try GrowingHolder.Machine._compositionSide(start, checkDeadlock: false))
        try reachesTwo(side)
    }

    @Test func explicitInputsStillLimitTheSearch() throws {
        let inputs = [GrowingInput.Machine.Action.take(value: 0)]
        let side = try #require(CompositionSide(GrowingInput(), inputs: inputs, checkDeadlock: false))
        let start = try #require(side.starts.first)
        let first = try #require(try side.moves(from: start).first?.to)
        #expect(try side.moves(from: first).isEmpty)
    }
}
