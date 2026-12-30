@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import Testing

struct CheckedPayloadTests {
    @Test func sameSenderStateHasDistinctArrivingArrays() throws {
        let start = try ParcelSender(configuredWith: .init())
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

    @Test func projectionDistinguishesIncomingFromPendingOutputs() throws {
        var sender = try ParcelSender(configuredWith: .init())
        _ = try sender.send(.send(reverse: false))
        sender._said = [.send(items: [9])]
        let token = try #require(TLAStateProjection.Token(validating: "requestedEffects"))
        let arrived = try sender.formalProjection(of: sender.snapshot)
        let held = try _heldFormal(ParcelSender.self, sender)
        #expect(try sender.exportedRecord() == .record(["sent": .bool(true)]))
        #expect(arrived.value(for: token) == .tuple([.record(["send": .record(["items": .tuple([.int(1), .int(2)])])])]))
        #expect(held.value(for: token) == .tuple([.record(["send": .record(["items": .tuple([.int(9)])])])]))
    }

    @Test func aStructPreservesItsArray() throws {
        let start = try BatchSender(configuredWith: .init())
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

    /// Every state reachable from the starts, and every edge, as (from, to, label) indices into the states.
    private static func graph<Machine: StateMachine>(_ starts: [Machine])
        throws -> (states: [Machine], edges: [(from: Int, to: Int, action: Machine.Action)]) {
        var states = starts, edges: [(from: Int, to: Int, action: Machine.Action)] = []
        var index = Dictionary(uniqueKeysWithValues: starts.enumerated().map { ($0.element.snapshot, $0.offset) })
        var next = 0
        while next < states.count {
            for (action, machine) in try states[next].successors() {
                let target = index[machine.snapshot] ?? {
                    states.append(machine)
                    index[machine.snapshot] = states.count - 1
                    return states.count - 1
                }()
                edges.append((next, target, action))
            }
            next += 1
        }
        return (states, edges)
    }

    @Test("An owned receiver takes the array inside the step: 3 states, one edge for each order")
    func ownedPairQueue() throws {
        let (states, edges) = try Self.graph(_CheckedSubject<OwnedParcelQueue>.initialMachines())
        // Hand count: the start; sent [1, 2] and received it; sent [2, 1] and received it. Two edges, both `send`.
        #expect(states.count == 3)
        let received = try states.map { try $0._systemModel().receiver.received }
        #expect(received == [[], [1, 2], [2, 1]] || received == [[], [2, 1], [1, 2]])
        let labeled = Set(edges.map { "\($0.from)->\(received[$0.to]) \($0.action)" })
        #expect(labeled == ["0->[1, 2] send(reverse: false)", "0->[2, 1] send(reverse: true)"], "\(labeled)")
    }

    @Test("A linked receiver takes the array in a later step: 5 states, each order delivered whole")
    func linkedPairQueue() throws {
        let (states, edges) = try Self.graph(_CheckedSubject<LinkedParcelQueue>.initialMachines())
        // Hand count: the start; each order sent and waiting in the inbox (2); each order delivered (2). Edges: the two
        // sends, then one delivery from each waiting state, which records exactly the waiting array.
        #expect(states.count == 5)
        let received = try states.map { try $0._systemModel().$receiver.member.received }
        let sent = try states.map { try $0._systemModel().sender.sent }
        #expect(edges.count == 4)
        var delivered: [[Int]] = []
        for edge in edges {
            if edge.from == 0 {
                #expect(sent[edge.to] && received[edge.to].isEmpty)
            } else {
                #expect(sent[edge.from] && received[edge.from].isEmpty)
                #expect("\(edge.action)".contains("deliver"))
                delivered.append(received[edge.to])
            }
        }
        // Each waiting state delivers the array its send made, in its order: no element dropped or repeated.
        #expect(Set(delivered) == [[1, 2], [2, 1]])
        for edge in edges where edge.from == 0 {
            let reverse = "\(edge.action)".contains("true")
            let onward = edges.filter { $0.from == edge.to }
            #expect(onward.count == 1)
            #expect(onward.map { received[$0.to] } == [reverse ? [2, 1] : [1, 2]])
        }
    }

    @Test func typedWire() throws {
        var machine = try _CheckedSubject<ArrayQueue>(configuredWith: .init())
        try machine.step(.send)
        #expect(try machine._systemModel().$receiver.member.received == [])
        try machine.step(.deliver_self__send_receiver)
        #expect(try machine._systemModel().$receiver.member.received == [1, 1, 2])
        #expect(try !machine.isEnabled(.deliver_self__send_receiver))
    }

    @Test func captureBeforeWrite() throws {
        var machine = try CollectionsSender(configuredWith: .init())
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
        let start = try ReplySender(configuredWith: .init())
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
        var sender = try EmptySender(configuredWith: .init())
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
