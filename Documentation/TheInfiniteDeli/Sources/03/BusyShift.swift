import DeliMenu
import SwiftTLA
import SwiftTLATesting
import Testing

private func readyCount(_ till: Till.Machine) throws -> Int {
    try Buzzer.allCases.filter { try till.isEnabled(.pickup(number: $0)) }.count
}

@Test func busyShift() throws {
    var till = try Till.Machine.makeMachine(configuration: .init(menu: Set(MenuItem.allCases), portions: 5))
    for number in Buzzer.allCases {
        let events = try till.send(.order(item: .reuben))
        #expect(events == [.buzzer(number: number), .ready(number: number)])
    }
    try till.send(.delivery)
    let busy = till.snapshot
    print("BEGIN busy")
    print("Pickup   Ready before   After pickup   After new order   After delivery")
    for number in [Buzzer.two, .five, .three, .one, .four] {
        let before = try readyCount(till)
        let lunch = try till.send(.pickup(number: number))
        #expect(lunch == [.sandwich(item: .reuben)])
        let after = try readyCount(till)
        let order = try till.send(.order(item: .reuben))
        #expect(order == [.buzzer(number: number), .ready(number: number)])
        let again = try readyCount(till)
        try till.send(.delivery)
        let restocked = try readyCount(till)
        #expect([before, after, again, restocked] == [5, 4, 5, 5])
        print("\(number.rawValue)        \(before)              \(after)              \(again)                 \(restocked)")
    }
    print("END busy")
    #expect(till.snapshot == busy)
}
