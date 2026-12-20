import SwiftTLA
import Testing

struct CheckedPayloadTests {
    @Test func sameSenderStateHasDistinctArrivingArrays() throws {
        let start = try ParcelSender.Machine.makeMachine()
        let edges = try start.successors()
        #expect(edges.count == 2)
        #expect(Set([start.snapshot] + edges.map { $0.machine.snapshot }).count == 3)
        for reverse in [false, true] {
            var machine = start
            let outputs = try machine.send(.send(reverse: reverse))
            guard outputs.count == 1, case .send(let items) = outputs[0] else {
                Issue.record("Expected one array")
                return
            }
            #expect(items == (reverse ? [2, 1] : [1, 2]))
            let projection = try machine.formalProjection(of: machine.snapshot)
            let token = try #require(TLAStateProjection.Token(validating: "requestedEffects"))
            let pair = TLAValue.tuple(reverse ? [.int(2), .int(1)] : [.int(1), .int(2)])
            #expect(projection.value(for: token) == .tuple([.record(["send": .record(["items": pair])])]))
            #expect(try machine.successors().isEmpty)
        }
    }

    @Test func aStructPreservesItsArray() throws {
        let start = try BatchSender.Machine.makeMachine()
        let edges = try start.successors()
        #expect(edges.count == 2)
        #expect(Set([start.snapshot] + edges.map { $0.machine.snapshot }).count == 3)
        for reverse in [false, true] {
            var machine = start
            let outputs = try machine.send(.send(reverse: reverse))
            guard outputs.count == 1, case .dispatched(let batch) = outputs[0] else {
                Issue.record("Expected one batch")
                return
            }
            #expect(batch.items == (reverse ? [2, 1] : [1, 2]))
            let projection = try machine.formalProjection(of: machine.snapshot)
            let token = try #require(TLAStateProjection.Token(validating: "requestedEffects"))
            let pair = TLAValue.tuple(reverse ? [.int(2), .int(1)] : [.int(1), .int(2)])
            #expect(projection.value(for: token) == .tuple([.record(["dispatched": .record(["batch": .record(["items": pair])])])]))
            #expect(try machine.successors().isEmpty)
        }
    }

    @Test func typedWire() throws {
        var machine = try ArrayQueue.Interleaving.makeMachine()
        try machine.step(.send)
        #expect(try look(machine._systemModel().$receiver.received) == [])
        try machine.step(.deliver_self__send_receiver)
        #expect(try look(machine._systemModel().$receiver.received) == [1, 1, 2])
        #expect(try !machine.isEnabled(.deliver_self__send_receiver))
    }

    @Test func captureBeforeWrite() throws {
        var machine = try CollectionsSender.Machine.makeMachine()
        let outputs = try machine.send(.share)
        try #require(outputs.count == 2)
        guard case .share(let members, let words, let packet, let status) = outputs[0], case .done = outputs[1] else {
            Issue.record("Expected share then done")
            return
        }
        #expect(members == Set([1, 2]))
        #expect(words == [2: "two", 1: "one"])
        #expect(packet == .data(items: [1, 1, 2]))
        #expect(status == nil)
        _ = try machine.formalProjection(of: machine.snapshot)
    }

    @Test func claimsSeeTheWholeArrivingValue() throws {
        let start = try ReplySender.Machine.makeMachine()
        let good = try start.checkReport(properties: [.exact], checkDeadlock: false, maximumStates: 4)
        guard case .exhausted(let graph) = good.outcome else {
            Issue.record("The complete array must match \(good)")
            return
        }
        #expect(graph.transitions.count == 3)
        let bad = try start.checkReport(properties: [.dropped], checkDeadlock: false, maximumStates: 4)
        guard case .counterexample = bad.outcome else {
            Issue.record("The array missing 5 must fail")
            return
        }
    }

    @Test func emptyValuesTakeTheirDeclaredTypes() throws {
        var sender = try EmptySender.Machine.makeMachine()
        let outputs = try sender.send(.begin)
        try #require(outputs.count == 1)
        guard case .empty(let items, let names, let status) = outputs[0] else { return }
        #expect(items.isEmpty && names.isEmpty && status == nil)
    }

    @Test func collectionIdentity() {
        let members = OutputField("members", Set([2, 1]))
        let words = OutputField("words", [1: "one", 2: "two"])
        #expect(Set([members, OutputField("members", Set([1, 2]))]).count == 1)
        #expect(Set([words, OutputField("words", [2: "two", 1: "one"])]).count == 1)
        #expect(OutputField("items", [2, 1]) != OutputField("items", [1, 2]))
        #expect(OutputField("items", [2, 1]) != OutputField("items", [2, 1, 1]))
    }
}
