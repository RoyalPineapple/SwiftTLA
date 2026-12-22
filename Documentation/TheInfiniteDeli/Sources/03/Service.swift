import DeliMenu
import SwiftTLA
import SwiftTLATesting
import Synchronization
import Testing

@Test func allTwenty() async throws {
    let events = Mutex([Counter]())
    let till = try await Till.Machine.Actor(configuration: .init(menu: Set(MenuItem.allCases), portions: 5)) {
        output, _, _ in events.withLock { $0.append(output) }
    }
    let menu = MenuItem.allCases
    for round in 1...5 {
        for item in menu { try await till.send(.order(item: item)) }
        try await till.settle()
        let before = try await till.model
        for item in menu { #expect(before.onHand(item) == 5 - round) }
        let pickups: [Buzzer] = [.three, .two, .four, .one]
        for number in pickups { try await till.send(.pickup(number: number)) }
        try await till.settle()
        let after = try await till.model
        #expect(before.made == after.made)
        #expect(after.rack == Buzzer.allCases)
        let served = events.withLock { Array($0.suffix(4)) }
        #expect(served == pickups.map { .sandwich(item: menu[$0.rawValue - 1]) })
    }
    for item in menu { try await till.send(.order(item: item)) }
    try await till.settle()
    let trace = events.withLock { $0 }
    #expect(Array(trace.suffix(4)) == menu.map { .soldOut(item: $0) })
    #expect(trace.count == 64)
    try await till.send(.delivery)
    try await till.send(.order(item: .reuben))
    try await till.settle()
    try await till.send(.pickup(number: .one))
    try await till.settle()
    let next = events.withLock { Array($0.dropFirst(64)) }
    #expect(next == [.buzzer(number: .one), .ready(number: .one), .sandwich(item: .reuben)])
    print("BEGIN menu")
    for item in menu {
        let count = trace.filter { $0 == .sandwich(item: item) }.count
        #expect(count == 5)
        print("\(item) collected: \(count)")
    }
    for event in trace.suffix(4) { print(event) }
    print("After delivery")
    for event in next { print(event) }
    print("END menu")
}

@Test func sixthCustomer() throws {
    var till = try Till.Machine.makeMachine(configuration: .init(menu: Set(MenuItem.allCases), portions: 5))
    for _ in Buzzer.allCases { try till.step(.order(item: .reuben)) }
    #expect(try !till.isEnabled(.order(item: .blt)))
    // Deliver one ticket. The only other turns before pickup are prepare, call and receive.
    try till.step(.deliver_self__send_kitchen)
    for _ in 1...3 {
        let turns = try till.successors().filter { $0.action != .deliver_self__send_kitchen }
        try #require(turns.count == 1)
        till = try #require(turns.first).machine
    }
    try till.step(.pickup(number: .one))
    var instead = till
    var restocked = till
    let refused = try till.send(.order(item: .reuben))
    let blt = try instead.send(.order(item: .blt))
    try restocked.step(.delivery)
    let accepted = try restocked.send(.order(item: .reuben))
    let calls = Buzzer.allCases.dropFirst().map { Counter.ready(number: $0) }
    #expect(refused == [.soldOut(item: .reuben)] + calls)
    #expect(blt == [.buzzer(number: .one)] + calls + [.ready(number: .one)])
    #expect(accepted == blt)
    #expect(try instead.send(.pickup(number: .one)) == [.sandwich(item: .blt)])
    #expect(try restocked.send(.pickup(number: .one)) == [.sandwich(item: .reuben)])
    print("BEGIN service")
    print("Reuben", refused)
    print("BLT", blt)
    print("Reuben after delivery", accepted)
    print("END service")
}
