import SwiftTLA
import SwiftTLAMacros

/// A kitchen that promises to call every ticket it takes, as the Infinite Deli's kitchen does.
@TLAModel
struct CallingKitchen {
    @Outputs enum TicketCall: Sendable { case ready(buzzer: Int) }
    private(set) var tickets: [Int] = []

    @Action mutating func accept(@In(1...2) buzzer: Int) {
        tickets.append(buzzer)
    }

    @Process private mutating func cook() async throws {
        while true { try await serve() }
    }

    @Step private mutating func serve() throws {
        try #when(!tickets.isEmpty)
        outputs.ready(buzzer: tickets[0])
        tickets.remove(at: 0)
    }

    @AlwaysEventually var everyTicketIsCalled: TotalMap<Int, Bool> {
        TotalMap(keys: 1...2) { buzzer in !tickets.contains { ticket in ticket == buzzer } }
    }

    /// The rail can stay busy for ever, since the till keeps ordering, but buzzer 1 keeps getting called.
    @AlwaysEventually var callsBuzzerOne: Bool { !tickets.contains { ticket in ticket == 1 } }
}

/// The same kitchen, which puts every ticket for buzzer 2 back at the end of the rail. It never calls buzzer 2.
@TLAModel
struct StuckKitchen {
    @Outputs enum TicketCall: Sendable { case ready(buzzer: Int) }
    private(set) var tickets: [Int] = []

    @Action mutating func accept(@In(1...2) buzzer: Int) {
        tickets.append(buzzer)
    }

    @Process private mutating func cook() async throws {
        while true { try await serve() }
    }

    @Step private mutating func serve() throws {
        try #when(!tickets.isEmpty)
        let next = tickets[0]
        tickets.remove(at: 0)
        if next == 2 {
            tickets.append(next)
        } else {
            outputs.ready(buzzer: next)
        }
    }

    @AlwaysEventually var everyTicketIsCalled: TotalMap<Int, Bool> {
        TotalMap(keys: 1...2) { buzzer in !tickets.contains { ticket in ticket == buzzer } }
    }
}

/// A till holding the calling kitchen. The kitchen's claims are checked over the till's runs.
@TLAModel
struct CallingTill {
    enum Slot: CaseIterable, Hashable, Sendable { case onRack, out, buzzing }

    @Linked(capacity: 2) var kitchen = CallingKitchen()
    private(set) var buzzers: TotalMap<Int, Slot> = TotalMap(keys: 1...2, repeating: .onRack)

    @Action mutating func order(@In(1...2) buzzer: Int) throws {
        try #when(buzzers[buzzer] == .onRack)
        buzzers[buzzer] = .out
        try $kitchen.send(.accept(buzzer: buzzer))
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func receive(_ call: CallingKitchen.TicketCall) {
        switch call {
        case .ready(let buzzer): buzzers[buzzer] = .buzzing
        }
    }

    @Fair(.each) @Action mutating func pickUp(@In(1...2) buzzer: Int) throws {
        try #when(buzzers[buzzer] == .buzzing)
        buzzers[buzzer] = .onRack
    }
}

/// A till holding the kitchen that never cooks for buzzer 2.
@TLAModel
struct StuckTill {
    enum Slot: CaseIterable, Hashable, Sendable { case onRack, out, buzzing }

    @Linked(capacity: 2) var kitchen = StuckKitchen()
    private(set) var buzzers: TotalMap<Int, Slot> = TotalMap(keys: 1...2, repeating: .onRack)

    @Action mutating func order(@In(1...2) buzzer: Int) throws {
        try #when(buzzers[buzzer] == .onRack)
        buzzers[buzzer] = .out
        try $kitchen.send(.accept(buzzer: buzzer))
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func receive(_ call: StuckKitchen.TicketCall) {
        switch call {
        case .ready(let buzzer): buzzers[buzzer] = .buzzing
        }
    }

    @Fair(.each) @Action mutating func pickUp(@In(1...2) buzzer: Int) throws {
        try #when(buzzers[buzzer] == .buzzing)
        buzzers[buzzer] = .onRack
    }
}
