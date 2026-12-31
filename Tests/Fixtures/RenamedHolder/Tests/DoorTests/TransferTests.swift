@testable import DoorClient
import SwiftTLA
import RelayKit
import SwiftTLATesting
import Testing

private func requireResult(for request: Chime.Input, in results: [Chime.Reply]) throws {
    try #require(results.count == 1)
    switch (request, results[0]) {
    case (.ring(let sent), .ring(let answer)): #expect(sent == answer)
    case (.mute, .mute(let answer)): #expect(!answer)
    case (.clear, .clear): break
    default: Issue.record("The request and answer differ")
    }
}

@Test func oneCallAndItsOwnReply() throws {
    let requests: [Chime.Input] = [.ring(loud: false), .ring(loud: true), .mute, .clear]
    for request in requests {
        var door = Exchange(receiver: Chime(), request: request)
        let turn = try #require(door._turnList.first { Exchange._linkedName($0) == "deliver" })
        let accepted = door._take(turn)
        #expect(accepted)
        #expect(door.receiver.calls == 1)
        try requireResult(for: request, in: door.observedResults)
        let terminal = door._take(turn)
        #expect(!terminal)
        #expect(door.observedResults.count == 1)
    }
}

@Test func refusedChildPublishesNothing() throws {
    var busy = Chime()
    _ = try busy.step(.clear)
    var door = Exchange(receiver: busy, request: .ring(loud: true))
    let start = door.structuralIdentity
    let turn = try #require(door._turnList.first { Exchange._linkedName($0) == "deliver" })
    let accepted = door._take(turn)
    #expect(!accepted)
    #expect(door.structuralIdentity == start)
    #expect(door.observedResults.isEmpty)
    let roots = try _CheckedSubject<Exchange>.initialMachines(configuration: .init(request: .ring(loud: true)))
    let root = try #require(roots.first)
    let blocked = try root._systemStored(door)
    let transitions = try blocked.successors()
    #expect(transitions.isEmpty)
    let after = try blocked._systemModelForStep()
    #expect(after.structuralIdentity == start)
    #expect(after.observedResults.isEmpty)
}

@Test func checkedForwarding() async throws {
    // Each check runs in a child process and needs a self-contained configuration.
    let loud = try await #check(Exchange.self, configuration: .init(request: .ring(loud: true)))
    let soft = try await #check(Exchange.self, configuration: .init(request: .ring(loud: false)))
    let mute = try await #check(Exchange.self, configuration: .init(request: .mute))
    let clear = try await #check(Exchange.self, configuration: .init(request: .clear))
    for report in [loud, soft, mute, clear] {
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 2)
    }
}

@Test func checkedMachinePublishesOneMatchingResponse() throws {
    let requests: [Chime.Input] = [.ring(loud: false), .ring(loud: true), .mute, .clear]
    for request in requests {
        let roots = try _CheckedSubject<Exchange>.initialMachines(configuration: .init(request: request))
        try #require(roots.count == 1)
        let root = try #require(roots.first)
        let before = try root._systemModelForStep()
        #expect(before.receiver.calls == 0)
        #expect(before.observedResults.isEmpty)
        let transitions = try root.successors()
        try #require(transitions.count == 1)
        let (turn, next) = try #require(transitions.first)
        #expect(turn == ._inside_self(.deliver))
        let call = try root.formalCall(for: turn)
        #expect(call.name == "deliver")
        #expect(call.arguments.isEmpty)
        let done = try next._systemModelForStep()
        #expect(done.receiver.calls == 1)
        let beforeFields = try root.describeFieldsForReport(root.snapshot)
        let afterFields = try root.describeFieldsForReport(next.snapshot)
        #expect(beforeFields.first { $0.name == "position" }?.value == #""deliver""#)
        #expect(afterFields.first { $0.name == "position" }?.value == #""Done""#)
        #expect(try root.describeForReport(next.snapshot).contains(#"position: "Done""#))
        try requireResult(for: request, in: done.observedResults)
        var direct = Exchange(receiver: Chime(), request: request)
        let step = try #require(direct._turnList.first { Exchange._linkedName($0) == "deliver" })
        let accepted = direct._take(step)
        try #require(accepted)
        #expect(done.structuralIdentity == direct.structuralIdentity)
        let tail = try next.successors()
        #expect(tail.isEmpty)
    }
}
