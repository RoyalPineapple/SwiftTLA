@testable import CheckFixtures
@testable import SwiftTLA
import Testing

struct LocalLifetimeTests {
    private func caller(_ key: Int, lifetime: Int = 1, process: Int = 1, site: Int = 1) -> LeasePool.Caller {
        LeasePool.caller(path: [7, 1], key: key, lifetime: lifetime, process: process, site: site)
    }

    @Test func oneOutstandingCallPerLiveProcessAcrossAliases() throws {
        func route(_ role: String = "buyer", copy: Int = 1, process: String = "run",
                   family: Int = 0, service: String = "inventory") -> LinkedReturnAddress {
            .init(hops: [.init(role: role, requirement: "stock", copy: copy)],
                  family: .int(family), process: process, site: 1, service: service, operation: "reserve", retired: false)
        }
        let current = route()
        let otherFamily = route(family: 1)
        let otherProcess = route(process: "refill")
        let independent = [route(copy: 2), route("seller")]
        var leases = LinkedLeases()
        let calls = try ([current, otherFamily, otherProcess] + independent).map {
            try leases.reserve($0, on: 2, through: [1], capacity: 6)
        }
        for endpoint in [2, 3] {
            #expect(throws: ModelCompositionError.callerAlreadyWaiting(route(service: "alias"))) {
                try leases.reserve(route(service: "alias"), on: endpoint, through: [1], capacity: 6)
            }
        }
        leases.retire(current.hops)
        #expect(calls.map(leases.disposition) == [.retire, .retire, .retire, .resume, .resume])
        let replacement = try leases.reserve(current, on: 2, through: [1], capacity: 6)
        #expect(!calls.contains(replacement))
        try leases.complete(calls[0], at: current)
        let retired = try leases.consume(calls[0])
        #expect(retired.disposition == .retire && retired.value == current)
        #expect(leases.disposition(replacement) == .resume)
        #expect(throws: ModelCompositionError.callerAlreadyWaiting(current)) {
            try leases.reserve(current, on: 2, through: [1], capacity: 6)
        }
    }

    @Test func sameTicketOnTwoEndpointsUsesItsOwnCallerLifetime() throws {
        func route(_ copy: Int, _ site: Int, _ service: String) -> LinkedReturnAddress {
            .init(hops: [.init(role: "team", requirement: service, copy: 7),
                         .init(role: "buyer", requirement: service, copy: copy)],
                  family: nil, process: "buy", site: site, service: service, operation: "reserve", retired: false)
        }
        let first = route(1, 1, "west"), second = route(2, 1, "east")
        var leases = LinkedLeases()
        var removed = first
        removed.retired = true
        #expect(throws: ModelCompositionError.invalidCaller(removed)) {
            try leases.reserve(removed, on: 4, through: [1, 2], capacity: 1)
        }
        #expect(throws: ModelCompositionError.invalidLeaseCapacity(endpoint: 4, capacity: 0)) {
            try leases.reserve(first, on: 4, through: [1, 2], capacity: 0)
        }
        let old = try leases.reserve(first, on: 4, through: [1, 2], capacity: 1)
        let live = try leases.reserve(second, on: 5, through: [1, 2], capacity: 1)
        #expect(old.address.ticket == live.address.ticket)
        try leases.complete(old, at: first)
        leases.retire(first.hops)
        let alias = route(2, 2, "other")
        #expect(throws: ModelCompositionError.callerAlreadyWaiting(alias)) {
            try leases.reserve(alias, on: 6, through: [1, 2], capacity: 1)
        }
        try leases.complete(live, at: second)
        #expect(throws: ModelCompositionError.callerAlreadyWaiting(alias)) {
            try leases.reserve(alias, on: 6, through: [1, 2], capacity: 1)
        }
        let replacement = try leases.reserve(first, on: 6, through: [1, 2], capacity: 1)
        #expect(try leases.consume(old).disposition == .retire)
        #expect(leases.disposition(replacement) == .resume)
        #expect(try leases.consume(live).disposition == .resume)
        let next = try leases.reserve(alias, on: 5, through: [1, 2], capacity: 1)
        #expect(leases.disposition(next) == .resume)
    }

    @Test func nestedRemovalRetiresBothQueuesAndLeavesOtherCopiesLive() throws {
        func route(_ parent: Int, _ child: Int) -> LinkedReturnAddress {
            .init(hops: [.init(role: "teams", requirement: "desk", copy: parent),
                         .init(role: "buyers", requirement: "stock", copy: child)],
                  family: nil, process: "buy", site: 2, service: "stock", operation: "reserve", retired: false)
        }
        let first = route(1, 1), second = route(1, 2), independent = route(2, 1)
        var leases = LinkedLeases()
        let ready = try leases.reserve(first, on: 4, through: [1, 3], capacity: 2)
        let queued = try leases.reserve(second, on: 5, through: [1, 3], capacity: 2)
        let unaffected = try leases.reserve(independent, on: 5, through: [1, 3], capacity: 2)
        #expect(throws: ModelCompositionError.invalidLease(endpoint: 4, ticket: ready.address.ticket, problem: .wrongRoute)) {
            try leases.complete(ready, at: independent)
        }
        #expect(leases.completion(ready) == nil)
        try leases.complete(ready, at: first)
        #expect(throws: ModelCompositionError.invalidLease(endpoint: 4, ticket: ready.address.ticket, problem: .noRequest)) {
            try leases.complete(ready, at: first)
        }
        #expect(throws: ModelCompositionError.callerAlreadyWaiting(first)) {
            try leases.reserve(first, on: 6, through: [1, 3], capacity: 2)
        }
        #expect(throws: ModelCompositionError.invalidLease(endpoint: 5, ticket: unaffected.address.ticket, problem: .noMatchingCompletion)) {
            try leases.consume(unaffected)
        }
        leases.retire(Array(first.hops.prefix(1)))
        #expect([ready, queued, unaffected].map(leases.disposition) == [.retire, .retire, .resume])
        let replacement = try leases.reserve(first, on: 4, through: [1, 3], capacity: 2)
        let retired = try leases.consume(ready)
        #expect(retired.disposition == .retire && retired.value == first)
        #expect(throws: ModelCompositionError.invalidLease(endpoint: 4, ticket: ready.address.ticket, problem: .noMatchingCompletion)) {
            try leases.consume(ready)
        }
        #expect(leases.disposition(replacement) == .resume)
        try leases.complete(replacement, at: first)
        let live = try leases.consume(replacement)
        #expect(live.disposition == .resume && live.value == first)
        #expect(leases.disposition(replacement) == .invalid)
    }

    @Test func projectionCarriesPendingCallsAndReadyRepliesToTheirMappedEndpoint() throws {
        func route(_ role: String, copy: Int) -> LinkedReturnAddress {
            .init(hops: [.init(role: role, requirement: "stock", copy: copy)],
                  family: nil, process: "buy", site: 1, service: "stock", operation: "reserve", retired: false)
        }
        let one = route("buyer", copy: 1), two = route("buyer", copy: 2)
        var source = LinkedLeases()
        let retired = try source.reserve(one, on: 4, through: [3], capacity: 2)
        let active = try source.reserve(two, on: 4, through: [3], capacity: 2)
        try source.complete(retired, at: one)
        var target = LinkedLeases()
        #expect(throws: ModelCompositionError.callerAlreadyWaiting(route("client", copy: 1))) {
            try target.carry(from: source, endpoint: 4, to: 7) { _ in (route("client", copy: 1), [5]) }
        }
        let existing = route("client", copy: 2)
        let existingCall = try target.reserve(existing, on: 6, through: [5], capacity: 1)
        try target.complete(existingCall, at: existing)
        #expect(throws: ModelCompositionError.callerAlreadyWaiting(existing)) {
            try target.carry(from: source, endpoint: 4, to: 7) { address in
                (route("client", copy: try #require(address.copy)), [5])
            }
        }
        #expect(try target.consume(existingCall).disposition == .resume)
        source.retire(one.hops)
        let replacement = try target.reserve(route("client", copy: 1), on: 6, through: [5], capacity: 1)

        try target.carry(from: source, endpoint: 4, to: 7) { address in
            (route("client", copy: try #require(address.copy)), [5])
        }
        let old = try target.call(at: 7, ticket: retired.address.ticket)
        let first = try #require(target.completion(old))
        let (new, second) = try target.request(at: 7, ticket: active.address.ticket)
        #expect(first == route("client", copy: 1) && second == route("client", copy: 2))
        #expect(old.caller.path == [5] && new.caller.path == [5])
        #expect(target.disposition(retired) == .invalid && target.disposition(active) == .invalid)
        #expect(target.disposition(old) == .retire && target.disposition(new) == .resume)
        #expect(target.disposition(replacement) == .resume)
        let receipt = try target.consume(old)
        #expect(receipt.disposition == .retire && receipt.value == first)
        target.retire(second.hops)
        #expect(target.disposition(new) == .retire)
        #expect(source.disposition(retired) == .retire && source.disposition(active) == .resume)
    }

    @Test func aliasesShareOnePoolButDistinctEndpointsCanUseTheSameTicket() throws {
        let first = caller(7)
        let second = caller(7, site: 2)
        var west = LeasePool(endpoint: 1, tickets: [0, 1], callers: [first, second])
        var east = LeasePool(endpoint: 2, tickets: [0, 1], callers: [first, second])
        #expect(west.firstAvailable() == 0)
        #expect(west.liveCaller(0) == nil)
        let westCall = try west.reserve(0, for: first)
        let eastCall = try east.reserve(0, for: first)
        #expect(westCall.address != eastCall.address)
        #expect(west.firstAvailable() == 1)
        #expect(west.liveCaller(0) == first)
        #expect(west.route(eastCall) == .invalid)
        var unrelated = LeasePool(endpoint: 1, tickets: [0], callers: [second])
        let forged = try unrelated.reserve(0, for: second)
        #expect(forged.address == westCall.address)
        #expect(west.route(forged) == .invalid)
        #expect(throws: Refusal(reason: "ticket unavailable")) { try west.reserve(0, for: second) }
        #expect(throws: Refusal(reason: "already waiting")) { try west.reserve(1, for: first) }
        let other = try west.reserve(1, for: second)
        #expect(try west.consume(other) == .resume)
        #expect(west.route(other) == .invalid)
        #expect(west.route(westCall) == .resume)
        #expect(east.route(eastCall) == .resume)
        #expect(!west.available(0))
        #expect(west.available(1))
    }

    @Test func exhaustedPoolKeepsEveryIdentityUntilTerminalConsumption() throws {
        let retired = caller(1)
        let active = caller(1, process: 2)
        let unrelated = caller(2)
        let next = caller(1, lifetime: 2)
        var pool = LeasePool(endpoint: 7, tickets: [3, 1, 2], callers: [retired, active, unrelated, next])
        #expect(pool.firstAvailable() == 3)
        let first = try pool.reserve(1, for: retired)
        let second = try pool.reserve(2, for: active)
        let third = try pool.reserve(3, for: unrelated)
        #expect(pool.liveCaller(2) == active)
        pool.retire(retired)
        #expect(pool.firstAvailable() == nil)
        #expect(pool.liveCaller(2) == nil)
        #expect(pool.route(first) == .retire)
        #expect(pool.route(second) == .retire)
        #expect(pool.route(third) == .resume)
        for ticket in pool.tickets {
            #expect(throws: Refusal(reason: "ticket unavailable")) { try pool.reserve(ticket, for: next) }
        }
        #expect(try pool.consume(second) == .retire)
        #expect(pool.available(2))
        #expect(pool.firstAvailable() == 2)
        #expect(!pool.available(1) && !pool.available(3))
        let replacement = try pool.reserve(2, for: next)
        #expect(pool.route(second) == .invalid)
        #expect(try pool.consume(first) == .retire)
        #expect(pool.route(replacement) == .resume)
        #expect(try pool.consume(third) == .resume)
        #expect(try pool.consume(replacement) == .resume)
        #expect(pool.pending.isEmpty && pool.retired.isEmpty)
    }

    @Test(arguments: [3, 4])
    func aRecreatedCallerCannotReceiveItsOldQueuedReply(capacity: Int) throws {
        let old = caller(7)
        let new = caller(7, lifetime: 2)
        var pool = LeasePool(endpoint: 1, tickets: [1, 2, 3], callers: [old, new])
        let first = try pool.reserve(1, for: old)
        let config = InventoryDriver.Configuration(
            offers: [.take(amount: 0)], tickets: [1, 2, 3],
            receiver: .init(initial: 2), inbox: .init(capacity: 1), outbox: .init(capacity: capacity))
        let root = try #require(try _CheckedSubject<InventoryDriver>.initialMachines(configuration: config).first)
        var driver = try root._systemModelForStep()
        let deliver = try #require(driver._turnList.first { InventoryDriver._linkedName($0) == "deliver" })
        try driver.post(.take(amount: 0), ticket: first.address.ticket)
        #expect(!pool.available(1))
        pool.retire(old)
        let replacement = try pool.reserve(2, for: new)
        #expect(throws: Refusal(reason: "ticket unavailable")) { try pool.reserve(1, for: new) }
        let delivered = driver._take(deliver)
        try #require(delivered)
        #expect(!pool.available(1))
        try driver.post(.take(amount: 0), ticket: replacement.address.ticket)
        // Even take(0) must have room for two possible events and a reply.
        // With the old reply queued, only the four-slot box can proceed.
        let pending = driver.structuralIdentity
        let admitted = driver._take(deliver)
        try #require(admitted == (capacity == 4))
        if !admitted {
            #expect(driver.structuralIdentity == pending)
            #expect(pool.route(replacement) == .resume)
        }
        for expected in [first, replacement] {
            guard case .reply(let ticket, .take(2)) = try driver.drain() else {
                Issue.record("The quiet operation should publish one reply")
                return
            }
            let receipt = try #require(pool.outstanding.first { $0.address.ticket == ticket })
            #expect(receipt == expected)
            let disposition = try pool.consume(receipt)
            if expected == first {
                #expect(disposition == .retire)
                #expect(pool.route(replacement) == .resume)
                if !admitted {
                    let retried = driver._take(deliver)
                    try #require(retried)
                }
            } else {
                #expect(disposition == .resume)
            }
        }
        #expect(pool.outstanding.isEmpty)
        let reused = try pool.reserve(1, for: new)
        #expect(reused.caller == new)
        #expect(pool.route(first) == .invalid)
        #expect(pool.route(reused) == .resume)
    }

    private enum Answer: Equatable, Sendable {
        case approved(Bool)
        case failure(Int)
    }

    @Test func twoFramesRetainTheirOwnRoutesAcrossReverseCompletion() throws {
        let left = caller(1)
        let right = caller(2)
        let broker = caller(9)
        let otherSite = caller(9, site: 2)
        var parent = LeasePool(endpoint: 1, tickets: [1, 2], callers: [left, right])
        var service = LeasePool(endpoint: 2, tickets: [11, 12], callers: [broker, otherSite])
        let a = try parent.reserve(1, for: left)
        let b = try parent.reserve(2, for: right)
        let x = try service.reserve(11, for: broker)
        let y = try service.reserve(12, for: otherSite)
        var frames = Continuations<Answer>(capacity: 2)
        var inbox = SwiftTLA.Mailbox<LeasePool.Call>(capacity: 2)
        inbox.append(a)
        inbox.append(b)
        try frames.suspend(inbox.current(), awaiting: x)
        inbox.removeFirst()
        #expect(throws: Refusal(reason: "duplicate continuation")) { try frames.suspend(b, awaiting: x) }
        try frames.suspend(inbox.current(), awaiting: y)
        inbox.removeFirst()
        #expect(inbox.pending.isEmpty)
        #expect(frames.waiting.map(\.upstream) == [a, b])
        #expect(throws: Refusal(reason: "no completed call")) { try frames.resume(a) }

        frames.receive(y, value: .failure(17))
        #expect(try service.consume(y) == .resume)
        #expect(frames.waiting.map(\.downstream) == [x])
        #expect(!parent.available(2))
        frames.receive(x, value: .approved(false))
        #expect(try service.consume(x) == .resume)
        #expect(service.outstanding.isEmpty)
        #expect(frames.ready.map(\.request) == [b, a])

        var outbox = SwiftTLA.Mailbox<Continuations<Answer>.Completion>(capacity: 1)
        outbox.append(try frames.resume(b))
        #expect(!outbox.hasRoom(for: 1))
        #expect(frames.ready.map(\.request) == [a])
        #expect(!parent.available(1) && !parent.available(2))
        let denial = try outbox.current()
        #expect(denial.request == b && denial.value == .failure(17))
        outbox.removeFirst()
        #expect(try parent.consume(denial.request) == .resume)
        #expect(parent.available(2) && !parent.available(1))
        #expect(throws: Refusal(reason: "no completed call")) { try frames.resume(b) }
        outbox.append(try frames.resume(a))
        let answer = try outbox.current()
        #expect(answer.request == a && answer.value == .approved(false))
        outbox.removeFirst()
        #expect(try parent.consume(answer.request) == .resume)
        #expect(frames.ready.isEmpty && frames.waiting.isEmpty)
        #expect(parent.outstanding.isEmpty)
    }

    @Test func retiredCompletionCannotWakeTheNextLifetime() throws {
        let prior = caller(1)
        let next = caller(1, lifetime: 2)
        var endpoint = ReplyEndpoint<Int, Int>(calls: LeasePool(endpoint: 2, tickets: [1, 2], callers: [prior, next]),
                                          replies: Continuations(capacity: 2))
        let original = try endpoint.reserve(1, for: prior, route: 17)
        endpoint.retire(prior)
        let current = try endpoint.reserve(2, for: next, route: 23)
        #expect(throws: Refusal(reason: "no completed call")) { try endpoint.consume(original) }
        #expect(endpoint.requests == [1: 17, 2: 23])
        try endpoint.complete(current, value: 23)
        try endpoint.complete(original, value: 17)
        #expect(throws: Refusal(reason: "not an outstanding call")) { try endpoint.complete(current, value: 23) }
        #expect(endpoint.replies.ready.map(\.value) == [23, 17])
        let retired = try endpoint.consume(original)
        #expect(retired.disposition == .retire && retired.value == 17)
        #expect(endpoint.replies.ready.map(\.value) == [23])
        let live = try endpoint.consume(current)
        #expect(live.disposition == .resume && live.value == 23)

        // Recycle the exact address. Only the caller lifetime distinguishes the old reply.
        let reused = try endpoint.reserve(1, for: next, route: 31)
        #expect(reused.address == original.address && reused.caller != original.caller)
        #expect(throws: Refusal(reason: "not an outstanding call")) { try endpoint.complete(original, value: 17) }
        #expect(endpoint.requests == [1: 31] && endpoint.replies.ready.isEmpty)
        try endpoint.complete(reused, value: 31)
        #expect(throws: Refusal(reason: "no completed call")) { try endpoint.consume(original) }
        let answer = try endpoint.consume(reused)
        #expect(answer.disposition == .resume && answer.value == 31)
        #expect(endpoint.calls.pending.isEmpty && endpoint.replies.ready.isEmpty)
    }

    @Test func closingTheReceiverDrainsTwoAcceptedCallsBeforeReuse() throws {
        let first = caller(7, process: 1)
        let second = caller(7, process: 2)
        var server = ReplyEndpoint<Int, Int>(
            calls: LeasePool(endpoint: 3, tickets: [1, 2, 3], callers: [first, second]),
            replies: Continuations(capacity: 3))
        var driver = StockDriver(receiver: UnitStock(), inbox: .init(capacity: 2),
                                 outbox: .init(capacity: 1), offers: [.take], tickets: [1, 2, 3])
        let deliver = try #require(driver._turnList.first { StockDriver._linkedName($0) == "deliver" })
        let a = try server.reserve(1, for: first, route: 7)
        let b = try server.reserve(2, for: second, route: 8)
        try driver.post(.take, ticket: a.address.ticket)
        try driver.post(.take, ticket: b.address.ticket)
        let held = try #require(driver.inbox.pending.first)
        server.close()
        try driver.close()
        let draining = driver.structuralIdentity
        #expect(throws: Refusal(reason: "receiver closed")) { try driver.close() }
        #expect(driver.structuralIdentity == draining)
        #expect(!server.calls.reusable && !driver.reusable)
        #expect(throws: Refusal(reason: "receiver closed")) { try server.reserve(3, for: first, route: 9) }
        #expect(held.ticket == a.address.ticket)
        #expect(driver.inbox.pending.map(\.ticket) == [1, 2])
        for expected in [a, b] {
            let delivered = driver._take(deliver)
            try #require(delivered)
            try server.complete(expected, value: expected == a ? 7 : 8)
            #expect(server.replies.ready.map(\.value) == [expected == a ? 7 : 8])
            #expect(throws: Refusal(reason: "receiver closed")) { try driver.post(.take, ticket: 3) }
            #expect(!server.calls.reusable && !driver.reusable)
            if expected == a {
                let declined = driver._take(deliver)
                #expect(!declined)
                #expect(driver.inbox.pending.map(\.ticket) == [2])
            }
            guard case .reply(let ticket, .take(let result)) = try driver.drain() else {
                Issue.record("The retiring receiver lost an addressed reply")
                return
            }
            #expect(ticket == expected.address.ticket)
            #expect(result == (expected == a ? 1 : 0))
            let receipt = try server.consume(expected)
            #expect(receipt.disposition == .resume && receipt.value == (expected == a ? 7 : 8))
            #expect(server.calls.reusable == (expected == b))
            #expect(driver.reusable == (expected == b))
        }
        #expect(server.calls.pending.isEmpty)
        #expect(driver.inbox.pending.isEmpty && driver.outbox.pending.isEmpty)
        #expect(throws: Refusal(reason: "receiver closed")) { try driver.step(.close) }
        #expect(driver.reusable)
    }
    @Test("A pending service poll cannot issue twice or spend an uncommitted false reply")
    func pollUntilCommitted() throws {
        let owner = caller(5)
        var endpoint = ReplyEndpoint<Int, Bool>(
            calls: LeasePool(endpoint: 2, tickets: [7], callers: [owner]), replies: Continuations(capacity: 1))
        guard case .ask(let request) = try endpoint.poll(3) else {
            Issue.record("The first poll must publish the request")
            return
        }
        #expect(request.address.ticket == 7 && request.caller == owner)
        guard case .waiting = try endpoint.poll(3) else {
            Issue.record("Polling a pending question must wait")
            return
        }
        #expect(endpoint.requests == [7: 3])
        try endpoint.complete(request, value: false)
        endpoint.close()
        for _ in 0..<2 {
            guard case .answered(let reply) = try endpoint.poll(3) else {
                Issue.record("A refused turn must leave the reply available")
                return
            }
            #expect(reply.request == request && !reply.value)
            #expect(!endpoint.calls.reusable)
        }
        let receipt = try endpoint.consume(request)
        #expect(receipt.disposition == .resume && !receipt.value)
        #expect(endpoint.accounted && endpoint.calls.reusable)
        #expect(throws: Refusal(reason: "receiver closed")) { try endpoint.poll(3) }
    }

}

private extension LeasePool {
    mutating func consume(_ call: Call) throws(Refusal) -> Disposition {
        try consume(endpoint: call.address.endpoint, ticket: call.address.ticket, caller: call.caller)
    }
}
