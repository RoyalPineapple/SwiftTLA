@testable import DeliMenu
import SwiftTLA
import SwiftTLAMacros

@TLAModel(outputs: Counter.self)
struct Deli {
    private(set) var onHand: TotalMap<MenuItem, Int> = TotalMap(repeating: 5)
    private(set) var paid: TotalMap<MenuItem, Int> = TotalMap(repeating: 0)
    private(set) var reserved: TotalMap<MenuItem, Int> = TotalMap(repeating: 0)
    private(set) var tickets: [Ticket] = []
    private(set) var buzzers: [Buzzer] = []
    private(set) var unclaimed: [Sandwich] = []
    private(set) var rack: [Int] = [1, 2, 3, 4, 5]

    func available(_ item: MenuItem) -> Int {
        onHand[item] - reserved[item]
    }

    @Action mutating func pay(_ item: MenuItem) throws {
        try #when(!rack.isEmpty)
        if available(item) > 0 {
            reserved[item] += 1
            paid[item] += 1
            let number = rack[0]
            rack.remove(at: 0)
            let buzzer = Buzzer(number: number, item: item)
            buzzers.append(buzzer)
            tickets.append(Ticket(number: number, item: item))
            outputs.buzzer(value: buzzer)
        } else {
            outputs.soldOut(item: item)
        }
    }

    @Fair @Action mutating func prepare() throws {
        try #when(!tickets.isEmpty)
        let ticket = tickets[0]
        try #when(onHand[ticket.item] > 0)
        onHand[ticket.item] -= 1
        reserved[ticket.item] -= 1
        tickets.remove(at: 0)
        let lunch = Sandwich(number: ticket.number, item: ticket.item)
        outputs.call(number: ticket.number, sandwich: lunch)
        if buzzers[0].number == ticket.number && lunch.number == ticket.number && buzzers[0].item == lunch.item {
            buzzers.remove(at: 0)
            rack.append(ticket.number)
        } else {
            unclaimed.append(lunch)
        }
    }

    @Invariant var enoughReubens: Bool { paid[.reuben] <= 5 }

    @Invariant var neverOversell: Bool {
        MenuItem.allCases.allSatisfy { item in paid[item] <= 5 }
    }

    @Invariant var rightSandwich: Bool { unclaimed.isEmpty && tickets.count == buzzers.count }
    @AlwaysEventually var everyoneEats: Bool { buzzers.isEmpty }

    @Invariant var enoughOnHand: Bool {
        MenuItem.allCases.allSatisfy { item in reserved[item] <= onHand[item] }
    }

    @Reachable var twentyServed: Bool {
        buzzers.isEmpty && MenuItem.allCases.allSatisfy { item in paid[item] == 5 }
    }
}
