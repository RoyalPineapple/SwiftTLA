import SwiftTLA
import SwiftTLAMacros

@Outputs
enum Lunch: Hashable, Sendable {
    case buzzer(value: OneEmployee.Buzzer)
    case sandwich(value: OneEmployee.Sandwich)
}

@TLAModel(outputs: Lunch.self)
struct OneEmployee {
    enum MenuItem: String, CaseIterable, Hashable, Sendable, FormalCollectionElement {
        case blt, grilledCheese, reuben, hotDog
    }

    struct Buzzer: Hashable, Sendable {
        let number: Int
        let item: MenuItem
    }

    struct Ticket: Hashable, Sendable, FormalCollectionElement {
        let number: Int
        let item: MenuItem
    }

    struct Sandwich: Hashable, Sendable {
        let number: Int
        let item: MenuItem
    }

    private(set) var rack: [Int] = [1, 2, 3, 4, 5]
    private(set) var tickets: [Ticket] = []
    var waiting: Int { tickets.count }

    @Action mutating func pay(_ item: MenuItem) throws {
        try #when(!rack.isEmpty)
        let number = rack[0]
        rack.remove(at: 0)
        let buzzer = Buzzer(number: number, item: item)
        let ticket = Ticket(number: number, item: item)
        tickets.append(ticket)
        outputs.buzzer(value: buzzer)
    }

    @Process private static func employee() async throws {
        while true { try await serve() }
    }

    @Step private mutating func serve() throws {
        try #when(waiting > 0)
        let ticket = tickets[0]
        tickets.remove(at: 0)
        let sandwich = Sandwich(number: ticket.number, item: ticket.item)
        rack.append(ticket.number)
        outputs.sandwich(value: sandwich)
    }
}
