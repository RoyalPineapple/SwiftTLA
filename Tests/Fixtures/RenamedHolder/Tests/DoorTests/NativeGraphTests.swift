@testable import DoorClient
import SwiftTLA
import SwiftTLATesting
import Testing

/// The two one-shot processes commute. The expected rows are independent
/// of the checking machine, the declaration record and the exported graph.
@Test func renamedHolderHasExactlyTheFourLabelledEdges() throws {
    var states = ["00": Door(receiver: Bell())]
    var pending = ["00"]
    while let key = pending.popLast() {
        let source = try #require(states[key])
        let expected = try #require(expectedTurns[key])
        var enabled: [String] = []
        for turn in source._turnList {
            let label = Door._linkedName(turn)
            var target = source
            guard target._take(turn) else {
                #expect(target.structuralIdentity == source.structuralIdentity)
                continue
            }
            enabled.append(label)
            let destination = (target.recorded ? "1" : "0") + (target.receiver.rang ? "1" : "0")
            #expect(expected[label] == destination)
            if let prior = states[destination] {
                #expect(target.structuralIdentity == prior.structuralIdentity)
            } else {
                states[destination] = target
                pending.append(destination)
            }
        }
        #expect(enabled.sorted() == expected.keys.sorted())
    }
    #expect(Set(states.keys) == Set(expectedTurns.keys))
}

private let expectedTurns: [String: [String: String]] = [
    "00": ["mark": "10", "receiver_ring": "01"],
    "10": ["receiver_ring": "11"],
    "01": ["mark": "11"],
    "11": [:]
]

/// Compare every ordinary native machine successor with the public input-free
/// process turns, including the two different histories that finish both steps.
@Test func checkingMachinePreservesReceiverStepsAndPositions() throws {
    let starts = try _CheckedSubject<Door>.initialMachines()
    try #require(starts.count == 1)
    let start = try #require(starts.first)
    let initial = try start._systemModelForStep()
    #expect(!initial.recorded && !initial.receiver.rang)
    var pending = starts
    var reached: [String: _CheckedSubject<Door>] = [:]
    while let here = pending.popLast() {
        let model = try here._systemModelForStep()
        let key = (model.recorded ? "1" : "0") + (model.receiver.rang ? "1" : "0")
        #expect(model.receiver.position == (model.receiver.rang ? .finished : .ring))
        if let prior = reached[key] {
            #expect(here.snapshot == prior)
            continue
        }
        reached[key] = here.snapshot
        let row = try #require(expectedTurns[key])
        var enabled: [String] = []
        let nextMachines = try here.successors()
        for (action, successor) in nextMachines {
            let call = try here.formalCall(for: action)
            #expect(call.arguments.isEmpty)
            // A raw successor has no receipt. Reporting cannot infer one from the endpoints.
            let recorded = try here._recordedTurn(action, from: here.snapshot, to: successor.snapshot)
            #expect(recorded == nil)
            let next = try successor._systemModelForStep()
            let destination = (next.recorded ? "1" : "0") + (next.receiver.rang ? "1" : "0")
            if model.recorded != next.recorded {
                #expect(action == ._inside_self(.mark))
                #expect(call.name == "mark")
            } else {
                #expect(action == ._inside_receiver(.ring))
                #expect(call.name == "receiver_ring")
            }
            #expect(row[call.name] == destination)
            enabled.append(call.name)
            pending.append(successor)
        }
        #expect(enabled.sorted() == row.keys.sorted())
    }
    #expect(Set(reached.keys) == Set(expectedTurns.keys))
}

/// Each goal has exactly one incoming edge. Check the actual receipt retained
/// by the checker for both choices, independently of successor enumeration.
@Test func checkedDoorTurnsIdentifyTheirSelectedLeaf() async throws {
    let report = try await #check(DoorWitnesses.self)
    #expect(report.outcome == .held)
    #expect(report.distinctStates == 4)
    for (goal, path, action) in [("markedFirst", "door", "mark"), ("rangFirst", "door.receiver", "ring")] {
        #expect(report.claims[goal] == .reached)
        let steps = try #require(report.witnesses[goal]?.steps)
        try #require(steps.count == 2)
        let trace = try #require(steps[1].turn)
        try #require(trace.events.moves.count == 1)
        let move = try #require(trace.events.moves.first)
        #expect(move.kind == .member)
        #expect(move.path == path)
        #expect(move.action == action)
    }
}
