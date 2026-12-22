import SwiftTLATesting
import SwiftTLA
import Testing

@Test func numberCheck() async throws {
    let bad = try await #check(PileDeli.self,
                               claims: \.rightNumber, failing: \.rightNumber)
    print("BEGIN number\n\(bad)\nEND number")
    let replay = try await bad.replay(on: PileDeli.Machine.Actor.self)
    let state = try replay._liveState
    #expect(!state.rightNumber)
    try showHandoff(state, label: "numbers")
}

@Test func fillingCheck() async throws {
    let bad = try await #check(PileDeli.self,
                               claims: \.rightSandwich, failing: \.rightSandwich)
    print("BEGIN pile\n\(bad)\nEND pile")
    let replay = try await bad.replay(on: PileDeli.Machine.Actor.self)
    let state = try replay._liveState
    #expect(!state.rightSandwich)
    try showHandoff(state, label: "replay")
}

private func showHandoff(_ state: PileDeli, label: String) throws {
    let call = try #require(state.counter.first)
    let item = try #require(state.receipts[call.number])
    print("BEGIN \(label)")
    print("Receipt \(call.number)  \(item)")
    print("Now serving \(call.number)")
    print("Sandwich \(call.sandwich.number)  \(call.sandwich.item)")
    print("END \(label)")
}

@Test func deliCheck() async throws {
    let report = try await #check(Deli.self)
    print("BEGIN deli\n\(report)\nEND deli")
}
