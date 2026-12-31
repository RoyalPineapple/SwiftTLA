@_spi(Checking) @testable import SwiftTLA
import Testing

struct RequestPolicyTests {
    private typealias Machine = _CheckedSubject<PendingSettlement>

    @Test(arguments: [false, true])
    func reservation(room: Bool) throws {
        var before = PendingSettlement()
        if room { before.makeRoom() }
        let machine = try Machine(configuredWith: .init())._systemStored(before)
        let take = Machine.Action.take
        let settle = Machine.Action._inside_search(.finish)
        let steps = try machine.successors()
        let actions = steps.map(\.action)
        let posted = actions.filter { $0 == take || $0 == settle }
        let expected: [Machine.Action] = room ? [take, settle] : [take]
        #expect(posted == expected)
        #expect(actions.contains(.record(item: 2)))
        #expect(!actions.contains(.record(item: 3)) && !actions.contains(.record(item: 5)))
        #expect(try machine.successors(for: .record(item: 5)).isEmpty)
        for step in steps where step.action == settle || step.action == take {
            let post = try step.machine._systemModelForStep()
            if step.action == settle {
                #expect(!post.search.pending && post.stock == 0 && post.grants == 1)
                #expect(try !step.machine.isEnabled(take))
            } else {
                #expect(post.grants == 2 && post.stock == 1)
            }
        }
    }

    @Test(arguments: [false, true])
    func receiverAfterEveryPrefix(room: Bool) throws {
        // T and I post and then deliver real requests. S is the receiver's
        // settlement turn. Exercise every continuation from each distinct state.
        let rows = room
            ? [("", "IST"), ("T", "IS"), ("S", "I"), ("I", "ST"),
               ("TS", "I"), ("TI", "S"), ("SI", ""), ("TSI", "")]
            : [("", "IT"), ("T", "I"), ("I", "T"), ("TI", "")]
        typealias Desk = _CheckedSubject<SettlementDesk>
        let start = try Desk(configuredWith: .init())
        let wire = try #require(start.wires.first { $0.carried != nil })
        func deliver(_ input: Desk.Action, from desk: Desk) throws -> Desk? {
            let posted = try desk.successors(for: input)
            guard posted.count == 1, let receiver = posted.first else {
                throw Unfinished(description: "Expected one post for \(input), found \(posted.count)")
            }
            let accepted = try receiver.successors(for: wire.delivery)
            #expect(accepted.count < 2)
            return accepted.first
        }
        let entry = room ? try #require(try deliver(.begin, from: start)) : start
        func moves(from desk: Desk, prefix: String) throws -> [Character: Desk] {
            var next: [Character: Desk] = [:]
            next["T"] = try deliver(.reserve, from: desk)
            if !prefix.contains("I") { next["I"] = try deliver(.submit(item: 5), from: desk) }
            let settle = try desk.successors().filter { !Desk._isInput($0.action) }
            #expect(settle.count < 2)
            next["S"] = settle.first?.machine
            return next
        }
        var frontier = ["": entry]
        for (prefix, expected) in rows {
            let removed = frontier.removeValue(forKey: prefix)
            let desk = try #require(removed)
            let next = try moves(from: desk, prefix: prefix)
            #expect(String(next.keys.sorted()) == expected, "After \(prefix)")
            for (move, destination) in next {
                let post = try destination.snapshot.models.model(wire.linkedMember, as: Machine.self)
                let path = prefix + String(move)
                #expect(post.stock == (path.contains("S") ? 0 : 1))
                #expect(post.search.pending == (room && !path.contains("S")))
                #expect(post.grants == (path.contains("T") ? 2 : 1))
                #expect(post.observed == (path.contains("I") ? 5 : 0))
                let external = try Machine(configuredWith: .init())._systemStored(post)
                #expect(try external.successors(for: .record(item: 5)).isEmpty)
                if rows.contains(where: { $0.0 == path }) { frontier[path] = destination }
            }
        }
        #expect(frontier.isEmpty)
    }

    @Test func reservedReturnHasItsOwnSlot() throws {
        let start = try _CheckedSubject<WaitingWithRoom>(configuredWith: .init())
        let sent = try #require(try start.steps().first { $0.action != .makeRoom })
        let requests = sent.successor.snapshot.queues.flatMap(\.pending)
        try #require(requests.count == 1)
        let address = try #require(requests[0].address)
        #expect(address.service == "svc" && address.operation == "ask")
        var active = sent.successor
        try active.step(.makeRoom)
        let request = try #require(active.wires.first { $0.carried != nil })
        try active.step(request.delivery)
        let replies = active.snapshot.queues.flatMap(\.pending)
        try #require(replies.count == 1)
        #expect(replies[0].address == address)
        #expect(try replies[0].value(as: Bool.self))

        let answer = try #require(active.wires.first { $0.carried == nil })
        let moves = try active.steps()
        #expect(try moves.contains { try $0.successor._systemModelForStep().settled })
        let resumed = try #require(moves.first { $0.action == answer.delivery }).successor
        let caller = try resumed._systemModelForStep()
        #expect(!caller.settled && caller.search.pending)
        #expect(try resumed.successors(for: answer.delivery).isEmpty)
        let next = try resumed.steps().map { try $0.successor._systemModelForStep() }
        #expect(next.contains { $0.returned && !$0.settled })
    }
}
