import DeliMenu
import SwiftTLA
import SwiftTLATesting
import Testing

// Vary how many portions have been made, how many are still on the shelf
// and how many more have been promised to customers.
@Test func everyStockCount() throws {
    var rows = 0
    var fullRackInUse = 0
    var deliveries = 0
    for item in MenuItem.allCases {
        let order = Till.Machine.Action.order(item: item)
        for made in 0...5 {
            var counter = try Till.Machine.makeMachine(configuration: .init(menu: Set(MenuItem.allCases), portions: 5))
            for _ in 0..<made { try counter.send(order) }
            for collected in 0...made {
                if collected > 0 {
                    #expect(try counter.send(.pickup(number: Buzzer.allCases[collected - 1])) == [.sandwich(item: item)])
                }
                let ready = made - collected
                for outstanding in 0...(5 - made) {
                    var till = counter
                    for _ in 0..<outstanding { try till.step(order) }
                    rows += 1
                    if ready + outstanding == Buzzer.allCases.count {
                        #expect(try !till.isEnabled(order))
                        fullRackInUse += 1
                        continue
                    }
                    var before = till
                    let answer = try #require(try before.send(order).first)
                    if made + outstanding == 5 {
                        #expect(answer == .soldOut(item: item))
                    } else {
                        guard case .buzzer = answer else {
                            Issue.record("Refused an available sandwich")
                            continue
                        }
                    }
                    if made > 0 {
                        try till.step(.delivery)
                        let next = try #require(try till.send(order).first)
                        guard case .buzzer = next else {
                            Issue.record("Refused a sandwich after a delivery")
                            continue
                        }
                        deliveries += 1
                    }
                }
            }
        }
    }
    #expect(rows == 224)
    #expect(fullRackInUse == 24)
    #expect(deliveries == 180)
    print("BEGIN stock")
    print("Stock combinations: \(rows)")
    print("All five buzzers out: \(fullRackInUse)")
    print("Retested after delivery: \(deliveries)")
    print("END stock")
}
