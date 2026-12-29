import SwiftTLA
import SwiftTLAMacros

/// Lowering.tla sends a ticket and consumes its answer in the callback.
/// A Swift async return has a fourth turn to resume its waiting process,
/// covered separately by StoreNativeGraphTests.
@TLAModel
struct TicketStock {
    @Outputs enum Output: Hashable, Sendable {
        case answered(ticket: Int, granted: Int)
    }
    private(set) var stock = 1

    @Action mutating func take(@In(1...2) ticket: Int) {
        let granted = stock
        stock = 0
        outputs.answered(ticket: ticket, granted: granted)
    }
}

@TLAModel
struct StockMail {
    @Linked var left: TicketStock
    @Linked var right: TicketStock
    private(set) var first = 0
    private(set) var second = 0

    @Action mutating func postFirst() throws {
        try $left.send(.take(ticket: 1))
        first = 1
    }

    @Action mutating func postSecond() throws {
        try $right.send(.take(ticket: 2))
        second = 1
    }

    @Action mutating func receive(@In(1...2) ticket: Int, @In(0...1) granted: Int) {
        if ticket == 1 {
            first = 2 + granted
        } else {
            second = 2 + granted
        }
    }
}

@Fair @TLAModel
struct OneOutlet1 {
    @Linked var desk = TicketStock()
    @Owned private(set) var mail = StockMail(left: \Self.$desk, right: \Self.$desk)

    @Outputs(of: \Self.$desk)
    private mutating func acceptDesk(_ result: TicketStock.Output) {
        switch result {
        case .answered(let ticket, let granted): mail.receive(ticket: ticket, granted: granted)
        }
    }

    @Process private static func firstRequest() async throws {
        try await postFirst()
    }

    @Step private mutating func postFirst() throws { try mail.postFirst() }

    @Process private static func secondRequest() async throws {
        try await postSecond()
    }

    @Step private mutating func postSecond() throws { try mail.postSecond() }

    @Temporal var completed: TemporalProperty { .eventually(mail.first >= 2 && mail.second >= 2) }
}

@Fair @TLAModel
struct OneOutlet2 {
    @Linked(capacity: 2, outboxCapacity: 1) var desk = TicketStock()
    @Owned private(set) var mail = StockMail(left: \Self.$desk, right: \Self.$desk)

    @Outputs(of: \Self.$desk)
    private mutating func acceptDesk(_ result: TicketStock.Output) {
        switch result {
        case .answered(let ticket, let granted): mail.receive(ticket: ticket, granted: granted)
        }
    }

    @Process private static func firstRequest() async throws {
        try await postFirst()
    }

    @Step private mutating func postFirst() throws { try mail.postFirst() }

    @Process private static func secondRequest() async throws {
        try await postSecond()
    }

    @Step private mutating func postSecond() throws { try mail.postSecond() }

    @Temporal var completed: TemporalProperty { .eventually(mail.first >= 2 && mail.second >= 2) }
}

@Fair @TLAModel
struct TwoOutlets1 {
    @Linked var west = TicketStock()
    @Linked var east = TicketStock()
    @Owned private(set) var mail = StockMail(left: \Self.$west, right: \Self.$east)

    @Outputs(of: \Self.$west)
    private mutating func acceptWest(_ result: TicketStock.Output) {
        switch result {
        case .answered(let ticket, let granted): mail.receive(ticket: ticket, granted: granted)
        }
    }

    @Outputs(of: \Self.$east)
    private mutating func acceptEast(_ result: TicketStock.Output) {
        switch result {
        case .answered(let ticket, let granted): mail.receive(ticket: ticket, granted: granted)
        }
    }

    @Process private static func firstRequest() async throws {
        try await postFirst()
    }

    @Step private mutating func postFirst() throws { try mail.postFirst() }

    @Process private static func secondRequest() async throws {
        try await postSecond()
    }

    @Step private mutating func postSecond() throws { try mail.postSecond() }

    @Temporal var completed: TemporalProperty { .eventually(mail.first >= 2 && mail.second >= 2) }
}

@Fair @TLAModel
struct TwoOutlets2 {
    @Linked(capacity: 2, outboxCapacity: 1) var west = TicketStock()
    @Linked(capacity: 2, outboxCapacity: 1) var east = TicketStock()
    @Owned private(set) var mail = StockMail(left: \Self.$west, right: \Self.$east)

    @Outputs(of: \Self.$west)
    private mutating func acceptWest(_ result: TicketStock.Output) {
        switch result {
        case .answered(let ticket, let granted): mail.receive(ticket: ticket, granted: granted)
        }
    }

    @Outputs(of: \Self.$east)
    private mutating func acceptEast(_ result: TicketStock.Output) {
        switch result {
        case .answered(let ticket, let granted): mail.receive(ticket: ticket, granted: granted)
        }
    }

    @Process private static func firstRequest() async throws {
        try await postFirst()
    }

    @Step private mutating func postFirst() throws { try mail.postFirst() }

    @Process private static func secondRequest() async throws {
        try await postSecond()
    }

    @Step private mutating func postSecond() throws { try mail.postSecond() }

    @Temporal var completed: TemporalProperty { .eventually(mail.first >= 2 && mail.second >= 2) }
}
