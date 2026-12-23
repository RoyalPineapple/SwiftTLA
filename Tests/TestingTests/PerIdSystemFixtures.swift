import SwiftTLA
import SwiftTLAMacros

/// Calls out each order it was given, in order.
@TLAModel
struct BuzzerKitchen {
    @Outputs enum KitchenCall: Sendable { case ready(buzzer: Int) }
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
}

/// The till of a deli with two buzzers and a kitchen that runs on its own. Every buzzer keeps coming back to the rack.
@TLAModel
struct BuzzerTill {
    enum Slot: CaseIterable, Hashable, Sendable { case onRack, out, buzzing }

    @Linked(capacity: 2) var kitchen = BuzzerKitchen()
    private(set) var buzzers: TotalMap<Int, Slot> = TotalMap(keys: 1...2, repeating: .onRack)

    @Action mutating func order(@In(1...2) buzzer: Int) throws {
        try #when(buzzers[buzzer] == .onRack)
        buzzers[buzzer] = .out
        try $kitchen.send(.accept(buzzer: buzzer))
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func receive(_ call: BuzzerKitchen.KitchenCall) {
        switch call {
        case .ready(let buzzer): buzzers[buzzer] = .buzzing
        }
    }

    @Fair(.each) @Action mutating func pickUp(@In(1...2) buzzer: Int) throws {
        try #when(buzzers[buzzer] == .buzzing)
        buzzers[buzzer] = .onRack
    }

    @AlwaysEventually var everyBuzzerComesBack: TotalMap<Int, Bool> {
        TotalMap(keys: 1...2) { buzzer in buzzers[buzzer] == .onRack }
    }
}

/// The same till, where nobody ever picks up buzzer 2.
@TLAModel
struct ForgetfulTill {
    enum Slot: CaseIterable, Hashable, Sendable { case onRack, out, buzzing }

    @Linked(capacity: 2) var kitchen = BuzzerKitchen()
    private(set) var buzzers: TotalMap<Int, Slot> = TotalMap(keys: 1...2, repeating: .onRack)

    @Action mutating func order(@In(1...2) buzzer: Int) throws {
        try #when(buzzers[buzzer] == .onRack)
        buzzers[buzzer] = .out
        try $kitchen.send(.accept(buzzer: buzzer))
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func receive(_ call: BuzzerKitchen.KitchenCall) {
        switch call {
        case .ready(let buzzer): buzzers[buzzer] = .buzzing
        }
    }

    @Fair(.each) @Action mutating func pickUp(@In(1...2) buzzer: Int) throws {
        try #when(buzzer != 2 && buzzers[buzzer] == .buzzing)
        buzzers[buzzer] = .onRack
    }

    @AlwaysEventually var everyBuzzerComesBack: TotalMap<Int, Bool> {
        TotalMap(keys: 1...2) { buzzer in buzzers[buzzer] == .onRack }
    }
}

