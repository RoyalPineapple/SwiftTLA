import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct TwoPosts {
    @Outputs enum Output: Hashable, Sendable {
        case notice
        case changed
    }

    private(set) var posted = 0

    @Action mutating func post() {
        outputs.notice()
        outputs.changed()
        posted += 1
    }
}

@TLAModel
struct PairSender {
    @Linked var recipient: TwoPosts
    private(set) var submitted = 0

    @Action mutating func post() throws {
        try $recipient.send(.post)
        submitted += 1
    }
}

@TLAModel
struct SelectOne {
    @Linked var pair = TwoPosts()
    @Owned private(set) var sender = PairSender(recipient: \Self.$pair)
    private(set) var count = 0

    @Process private static func submit() async throws {
        try await first()
        try await second()
    }

    @Step private mutating func first() throws { try sender.post() }
    @Step private mutating func second() throws { try sender.post() }

    @Outputs(of: \Self.$pair)
    private mutating func receive(_ event: TwoPosts.Output) {
        switch event {
        case .notice: break
        case .changed: count += 1
        }
    }

    @Invariant var bounded: Bool { count <= 2 }
}

@TLAModel
struct SelectBoth {
    @Linked(capacity: 1, outboxCapacity: 2) var pair = TwoPosts()
    @Owned private(set) var sender = PairSender(recipient: \Self.$pair)
    private(set) var count = 0

    @Process private static func submit() async throws {
        try await first()
        try await second()
    }

    @Step private mutating func first() throws { try sender.post() }
    @Step private mutating func second() throws { try sender.post() }

    @Outputs(of: \Self.$pair)
    private mutating func receive(_ event: TwoPosts.Output) {
        switch event {
        case .notice: count += 10
        case .changed: count += 1
        }
    }

    @Invariant var bounded: Bool { count <= 22 }
}

@TLAModel
struct FilteredDesk {
    @Outputs enum Output: Hashable, Sendable {
        case notice
        case issued(number: Int)
    }

    private(set) var next = 0

    @Action mutating func take() -> Int {
        next += 1
        outputs.notice()
        outputs.issued(number: next)
        return next
    }
}

@TLAModel
struct TicketHolder {
    @Linked var desk: FilteredDesk
    private(set) var number = 0

    @Process private mutating func order() async throws {
        number = try await desk.take()
    }
}

@TLAModel
struct FilteredBatch {
    @Linked(capacity: 2, outboxCapacity: 4) var desk = FilteredDesk()
    @Owned private(set) var left = TicketHolder(desk: \Self.$desk)
    @Owned private(set) var right = TicketHolder(desk: \Self.$desk)
    private(set) var issued: [Int] = []

    @Outputs(of: \Self.$desk)
    private mutating func receive(_ event: FilteredDesk.Output) {
        switch event {
        case .notice: break
        case .issued(let number): issued.append(number)
        }
    }

    @Invariant var announcedFirst: Bool {
        left.number <= issued.count && right.number <= issued.count
    }
}
