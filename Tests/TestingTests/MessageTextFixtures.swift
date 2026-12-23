import SwiftTLA
import SwiftTLAMacros

@Outputs enum DeskReply: Sendable {
    case sorted(number: Int, note: String, urgent: Bool, seen: Set<Int>, order: [Int])
}

@TLAModel(outputs: DeskReply.self)
struct SortingDesk {
    private(set) var number = 0

    @Action mutating func take(@In(0...3) number: Int, @In(["fragile", "heavy"]) note: String, urgent: Bool) {
        self.number = number
        outputs.sorted(number: number, note: note, urgent: urgent, seen: [2, 1], order: [2, 1])
    }
}

/// A request and an output that together carry each kind of value the two models can share without a common module.
@TLAModel
struct PostOffice {
    @Linked var desk = SortingDesk()
    private(set) var sent = false
    private(set) var parcels: [Int] = []

    @Action mutating func post() throws {
        try #when(!sent)
        sent = true
        try $desk.send(.take(number: 3, note: "fragile", urgent: true))
    }

    @Outputs(of: \Self.$desk)
    private mutating func deskSaid(_ output: DeskReply) {
        switch output {
        case .sorted(let number, _, _, _, _): parcels.append(number)
        }
    }

    @Invariant var nothingSorted: Bool { parcels.isEmpty }
}

/// The answer to an awaited call travels as a message too.
@Fair @TLAModel
struct SingleCheckout {
    @Linked var inventory = Inventory()
    private(set) var reserved = false

    @Process private mutating func buy() async throws {
        reserved = try await inventory.reserve()
    }

    @Invariant var nothingReserved: Bool { !reserved }
}
