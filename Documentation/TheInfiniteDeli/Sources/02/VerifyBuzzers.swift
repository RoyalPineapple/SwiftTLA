import DeliMenu
import SwiftTLA
import SwiftTLATesting
import Testing

@Test func checkAllBuzzers() async throws {
    let report = try await #check(Till.self, configuration: .init(menu: [.blt, .grilledCheese]))
    #expect(report.outcome == .held)
    #expect(!report.claims.values.contains(.notReached))
    print("BEGIN five\n\(report)\nEND five")
}

@Test func checkKitchenAlone() async throws {
    let report = try await #check(Kitchen.self)
    #expect(report.outcome == .held)
    print("BEGIN kitchen\n\(report)\nEND kitchen")
}

@Test func checkTillAlone() async throws {
    let report = try await #check(TillAlone.self, configuration: .init(menu: Set(MenuItem.allCases)))
    #expect(report.outcome == .held)
    #expect(!report.claims.values.contains(.notReached))
    print("BEGIN alone\n\(report)\nEND alone")
}

@Test func checkAllFillings() throws {
    let menu = MenuItem.allCases
    var lunches: [[MenuItem]] = [[]]
    for _ in Buzzer.allCases {
        lunches = lunches.flatMap { orders in menu.map { orders + [$0] } }
    }
    for orders in lunches {
        var till = try Till.Machine.makeMachine(configuration: .init(menu: Set(menu)))
        for item in orders.dropLast() { try till.step(.order(item: item)) }
        let last = try #require(orders.last)
        let calls = try till.send(.order(item: last))
        #expect(calls == [.buzzer(number: .five)] + Buzzer.allCases.map { .ready(number: $0) })
        for (number, item) in zip(Buzzer.allCases, orders).reversed() {
            #expect(try till.send(.pickup(number: number)) == [.sandwich(item: item)])
        }
    }
    #expect(lunches.count == 1_024)
    print("BEGIN deli\nFive orders, four fillings: \(lunches.count) combinations\nEND deli")
}
