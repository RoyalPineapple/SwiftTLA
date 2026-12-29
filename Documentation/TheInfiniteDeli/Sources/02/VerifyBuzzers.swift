import DeliMenu
import SwiftTLA
import SwiftTLATesting
import Testing

@Test func checkAllBuzzers() async throws {
    let report = try await #check(Deli.self, configuration: .init(menu: [.blt, .grilledCheese]))
    #expect(report.outcome == .held)
    #expect(!report.claims.values.contains(.notReached))
    print("BEGIN whole\n\(report)\nEND whole")
}

@Test func checkAllFillings() throws {
    let menu = MenuItem.allCases
    var lunches: [[MenuItem]] = [[]]
    for _ in Buzzer.allCases {
        lunches = lunches.flatMap { orders in menu.map { orders + [$0] } }
    }
    for orders in lunches {
        var deli = try Deli.Interleaving.makeMachine(configuration: .init(menu: Set(menu)))
        for item in orders.dropLast() { try deli.step(.order(item: item)) }
        let last = try #require(orders.last)
        let calls = try deli.send(.order(item: last))
        #expect(calls == [.buzzer(number: .three)] + Buzzer.allCases.map { .ready(number: $0) })
        for (number, item) in zip(Buzzer.allCases, orders).reversed() {
            #expect(try deli.send(.pickup(number: number)) == [.sandwich(item: item)])
        }
    }
    #expect(lunches.count == 64)
    print("BEGIN deli\nThree orders, four fillings: \(lunches.count) combinations\nEND deli")
}
