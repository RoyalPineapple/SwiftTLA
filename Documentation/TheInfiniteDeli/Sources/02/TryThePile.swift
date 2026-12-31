import DeliMenu
import SwiftTLA
import SwiftTLATesting
import Synchronization
import Testing

/// Who is at the till. The cashier's buzzer goes to the person whose order it answers.
enum Customer: Hashable, Sendable {
    case you, me
    @TaskLocal static var atTill: Customer?
}

@Test func tryThePile() async throws {
    var overlap = 0
    var reversed = 0
    var wrong = 0
    var sample: [PileDeli.Output] = []
    for run in 1...100 {
        let log = Mutex([PileDeli.Output]())
        let buzzers = Mutex([Customer: Buzzer]())
        let deli = try await PileDeli.Actor(configuration: .init(menu: [.blt, .grilledCheese])) {
            output, _, _ in
            log.withLock { $0.append(output) }
            if case .buzzer(let number) = output, let customer = Customer.atTill {
                buzzers.withLock { $0[customer] = number }
            }
        }
        // We walk up together. Neither of us waits for the other's buzzer.
        async let yours: Void = Customer.$atTill.withValue(.you) { try await deli.send(.order(item: .blt)) }
        async let mine: Void = Customer.$atTill.withValue(.me) { try await deli.send(.order(item: .grilledCheese)) }
        _ = try await (yours, mine)
        try await deli.settle()
        let orders = log.withLock { $0 }
        let calls = orders.compactMap { event -> Buzzer? in
            if case .ready(let number) = event { return number }
            return nil
        }
        try #require(orders.count == 4 && calls.count == 2 && Set(calls) == [.one, .two])
        if orders[1] == .buzzer(number: .two) { overlap += 1 }
        if calls != [.one, .two] { reversed += 1 }

        let held = buzzers.withLock { $0 }
        try await deli.send(.pickup(number: try #require(held[.me])))
        try await deli.send(.pickup(number: try #require(held[.you])))
        try await deli.settle()
        let events = log.withLock { $0 }
        if Array(events.suffix(2)) != [.sandwich(item: .grilledCheese), .sandwich(item: .blt)] {
            wrong += 1
        }
        if run == 1 { sample = events }
    }
    print("BEGIN trials")
    for event in sample { print(event) }
    print("Both buzzers before the first call: \(overlap) of 100")
    print("Called out of order: \(reversed) of 100")
    print("Wrong sandwich at pickup: \(wrong) of 100")
    print("END trials")
}
