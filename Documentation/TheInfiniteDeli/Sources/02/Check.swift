import SwiftTLATesting
import SwiftTLA
import Testing

@Test func numberCheck() async throws {
    let bad = try await #check(PileDeli.self,
                               claims: \.firstInFirstOut, failing: \.firstInFirstOut)
    print("BEGIN number\n\(bad)\nEND number")
    let replay = try await bad.replay(on: PileDeli.Machine.Actor.self)
    let state = try replay._liveState
    #expect(!state.firstInFirstOut)
    #expect(state.rightSandwich)
    let first = try #require(state.buzzers.first)
    let call = try #require(state.counter.first)
    print("BEGIN numbers")
    print("First waiting  \(first.number)  \(first.item)")
    print("Buzzer called  \(call.number)")
    print("Sandwich       \(call.sandwich.number)  \(call.sandwich.item)")
    print("END numbers")
}

@Test func fillingCheck() async throws {
    let bad = try await #check(MixedDeli.self,
                               claims: \.rightSandwich, failing: \.rightSandwich)
    print("BEGIN mixed\n\(bad)\nEND mixed")
    let replay = try await bad.replay(on: MixedDeli.Machine.Actor.self)
    let state = try replay._liveState
    #expect(state.firstInFirstOut)
    #expect(!state.rightSandwich)
    let first = try #require(state.buzzers.first)
    let call = try #require(state.counter.first)
    print("BEGIN replay")
    print("First waiting  \(first.number)  \(first.item)")
    print("Buzzer called  \(call.number)")
    print("Sandwich       \(call.sandwich.number)  \(call.sandwich.item)")
    print("END replay")
}
