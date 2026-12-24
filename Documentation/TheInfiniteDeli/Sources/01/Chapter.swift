import SwiftTLA
import SwiftTLAMacros

/// A roll of 100 tickets. The test decides when to order and when to serve.
@TLAModel
struct Deli {
    @Outputs
    enum Counter: Hashable, Sendable {
        case ticket(number: Int)
        case sandwich(ticket: Int)
    }
    private(set) var lastTicket = 0
    private(set) var nowServing = 0

    var waiting: Int { lastTicket - nowServing }

    @Action mutating func order() throws {
        try #when(lastTicket < 100)
        lastTicket += 1
        outputs.ticket(number: lastTicket)
    }

    @Action mutating func serve() throws {
        try #when(waiting > 0)
        nowServing += 1
        outputs.sandwich(ticket: nowServing)
    }

    @Invariant var signNeverGoesBack: Bool {
        nowServing >= previous.nowServing
    }

    @Invariant var oneTicketAtATime: Bool {
        let sold = lastTicket - previous.lastTicket
        let called = nowServing - previous.nowServing
        return sold >= 0 && called >= 0 && sold + called <= 1
    }

    @Reachable var everyoneCanGetASandwich: Bool { nowServing == 100 }

    @AlwaysEventually var lineEmpties: Bool { waiting == 0 }
}

/// The counter skips a ticket.
@TLAModel
struct SkippingDeli {
    @Outputs
    enum Counter: Hashable, Sendable {
        case ticket(number: Int)
        case sandwich(ticket: Int)
    }
    private(set) var lastTicket = 0
    private(set) var nowServing = 0

    var waiting: Int { lastTicket - nowServing }

    @Action mutating func order() throws {
        try #when(lastTicket < 100)
        lastTicket += 1
        outputs.ticket(number: lastTicket)
    }

    @Action mutating func serve() throws {
        try #when(waiting > 0)
        nowServing += 2
        outputs.sandwich(ticket: nowServing)
    }

    @Invariant var signNeverGoesBack: Bool {
        nowServing >= previous.nowServing
    }

    @Invariant var neverSkipsATicket: Bool {
        nowServing == previous.nowServing || nowServing == previous.nowServing + 1
    }

    @Invariant var oneTicketAtATime: Bool {
        let sold = lastTicket - previous.lastTicket
        let called = nowServing - previous.nowServing
        return sold >= 0 && called >= 0 && sold + called <= 1
    }
}

/// Paying moves the sign.
@TLAModel
struct PayMovesSignDeli {
    @Outputs
    enum Counter: Hashable, Sendable {
        case ticket(number: Int)
        case sandwich(ticket: Int)
    }
    private(set) var lastTicket = 0
    private(set) var nowServing = 0

    var waiting: Int { lastTicket - nowServing }

    @Action mutating func order() throws {
        try #when(lastTicket < 100)
        lastTicket += 1
        outputs.ticket(number: lastTicket)
        nowServing += 1
    }

    @Action mutating func serve() throws {
        try #when(waiting > 0)
        nowServing += 1
        outputs.sandwich(ticket: nowServing)
    }

    @Invariant var neverSkipsATicket: Bool {
        nowServing == previous.nowServing || nowServing == previous.nowServing + 1
    }

    @Invariant var oneTicketAtATime: Bool {
        let sold = lastTicket - previous.lastTicket
        let called = nowServing - previous.nowServing
        return sold >= 0 && called >= 0 && sold + called <= 1
    }
}

/// The deli hires someone to make the sandwiches.
@TLAModel
struct StaffedDeli {
    @Outputs
    enum Counter: Hashable, Sendable {
        case ticket(number: Int)
        case sandwich(ticket: Int)
    }
    private(set) var lastTicket = 0
    private(set) var nowServing = 0

    var waiting: Int { lastTicket - nowServing }

    @Action mutating func order() throws {
        try #when(lastTicket < 100)
        lastTicket += 1
        outputs.ticket(number: lastTicket)
    }

    @Process private static func employee() async throws {
        while try await serve() {}
    }

    @Step private mutating func serve() throws -> Bool {
        try #when(waiting > 0)
        nowServing += 1
        outputs.sandwich(ticket: nowServing)
        return nowServing < 100
    }

    @Invariant var oneTicketAtATime: Bool {
        let sold = lastTicket - previous.lastTicket
        let called = nowServing - previous.nowServing
        return sold >= 0 && called >= 0 && sold + called <= 1
    }

    @Reachable var everyoneCanGetASandwich: Bool { nowServing == 100 }

    @AlwaysEventually var lineEmpties: Bool { waiting == 0 }

    @EventuallyAlways var staffGoHome: Bool { waiting == 0 }
}

/// On a quiet shift the next customer comes in only after the last one leaves.
@TLAModel
struct QuietDeli {
    private(set) var waiting = 0

    @Fair @Action mutating func order() throws {
        try #when(waiting == 0)
        waiting += 1
    }

    @Process private static func employee() async throws {
        while true { try await serve() }
    }

    @Step private mutating func serve() throws {
        try #when(waiting > 0)
        waiting -= 1
    }

    @AlwaysEventually var lineEmpties: Bool { waiting == 0 }
    @EventuallyAlways var staffGoHome: Bool { waiting == 0 }
}

/// The customers never stop coming.
@TLAModel
struct EndlessDeli {
    @Outputs
    enum Counter: Hashable, Sendable {
        case ticket(number: Int)
        case sandwich(ticket: Int)
    }
    private(set) var lastTicket = 0
    private(set) var nowServing = 0

    var waiting: Int { lastTicket - nowServing }

    @Fair @Action mutating func order() throws {
        lastTicket += 1
        outputs.ticket(number: lastTicket)
    }

    @Process private static func employee() async throws {
        while try await serve() {}
    }

    @Step private mutating func serve() throws -> Bool {
        try #when(waiting > 0)
        nowServing += 1
        outputs.sandwich(ticket: nowServing)
        return true
    }

    @Invariant var oneTicketAtATime: Bool {
        let sold = lastTicket - previous.lastTicket
        let called = nowServing - previous.nowServing
        return sold >= 0 && called >= 0 && sold + called <= 1
    }

    @AlwaysEventually var lineEmpties: Bool { waiting == 0 }

    @EventuallyAlways var staffGoHome: Bool { waiting == 0 }
}

/// 150 sandwiches, and the customers keep coming.
@TLAModel
struct SoldOutDeli {
    @Outputs
    enum Counter: Hashable, Sendable {
        case ticket(number: Int)
        case sandwich(ticket: Int)
    }
    private(set) var lastTicket = 0
    private(set) var nowServing = 0
    private(set) var sandwiches = 150

    var waiting: Int { lastTicket - nowServing }

    @Fair @Action mutating func order() throws {
        lastTicket += 1
        outputs.ticket(number: lastTicket)
    }

    @Process private static func employee() async throws {
        while try await serve() {}
    }

    @Step private mutating func serve() throws -> Bool {
        try #when(waiting > 0 && sandwiches > 0)
        nowServing += 1
        outputs.sandwich(ticket: nowServing)
        sandwiches -= 1
        return true
    }

    @Invariant var oneTicketAtATime: Bool {
        let sold = lastTicket - previous.lastTicket
        let called = nowServing - previous.nowServing
        return sold >= 0 && called >= 0 && sold + called <= 1
    }

    @Invariant var enoughSandwiches: Bool { waiting <= sandwiches }
}

/// Closing time: the counter stops taking orders when every sandwich left is spoken for.
@TLAModel
struct ClosingDeli {
    @Outputs
    enum Counter: Hashable, Sendable {
        case ticket(number: Int)
        case sandwich(ticket: Int)
    }
    private(set) var lastTicket = 0
    private(set) var nowServing = 0
    private(set) var sandwiches = 150

    var waiting: Int { lastTicket - nowServing }

    @Fair @Action mutating func order() throws {
        try #when(waiting < sandwiches)
        lastTicket += 1
        outputs.ticket(number: lastTicket)
    }

    @Process private static func employee() async throws {
        while try await serve() {}
    }

    @Step private mutating func serve() throws -> Bool {
        try #when(waiting > 0 && sandwiches > 0)
        nowServing += 1
        outputs.sandwich(ticket: nowServing)
        sandwiches -= 1
        return sandwiches > 0
    }

    @Invariant var oneTicketAtATime: Bool {
        let sold = lastTicket - previous.lastTicket
        let called = nowServing - previous.nowServing
        return sold >= 0 && called >= 0 && sold + called <= 1
    }

    @Invariant var enoughSandwiches: Bool { waiting <= sandwiches }

    @Reachable var everySandwichCanBeSold: Bool { sandwiches == 0 }

    @AlwaysEventually var lineEmpties: Bool { waiting == 0 }

    @EventuallyAlways var staffGoHome: Bool { waiting == 0 && sandwiches == 0 }
}
