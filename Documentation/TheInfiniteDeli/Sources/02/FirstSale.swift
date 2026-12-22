import SwiftTLA
import SwiftTLATesting
import Testing

@Test func firstSale() throws {
    var deli = try ManualDeli.Machine.makeMachine()
    let payment = try deli.send(.pay(item: .blt))
    let kitchen = deli.state
    #expect(payment == [.buzzer(value: .init(number: 1, item: .blt))])
    #expect(kitchen.tickets == [ManualDeli.Ticket(number: 1, item: .blt)])
    #expect(kitchen.tickets.count == 1)
    #expect(kitchen.rack == [2, 3, 4, 5])
    guard case .buzzer(let buzzer) = payment.first else {
        Issue.record("Missing buzzer")
        return
    }

    let pickup = try deli.send(.serve)
    let after = deli.state
    #expect(pickup == [.sandwich(value: .init(number: 1, item: .blt))])
    #expect(after.tickets.count == 0)
    #expect(after.rack == [2, 3, 4, 5, 1])
    guard case .sandwich(let sandwich) = pickup.first else {
        Issue.record("Missing sandwich")
        return
    }

    print("BEGIN sale")
    print("Buzzer \(buzzer.number)  \(buzzer.item)")
    print("Kitchen ticket \(kitchen.tickets[0].number)  \(kitchen.tickets[0].item)")
    print("Waiting \(kitchen.tickets.count)  Rack \(kitchen.rack)")
    print("Sandwich \(sandwich.number)  \(sandwich.item)")
    print("Waiting \(after.tickets.count)  Rack \(after.rack)")
    print("END sale")
}

@Test func twoWaiting() throws {
    var deli = try ManualDeli.Machine.makeMachine()
    let yours = try deli.send(.pay(item: .blt))
    let mine = try deli.send(.pay(item: .grilledCheese))
    let queue = deli.state.tickets
    #expect(queue.map(\.number) == [1, 2])
    #expect(queue.map(\.item) == [.blt, .grilledCheese])
    #expect(deli.state.rack == [3, 4, 5])

    let first = try deli.send(.serve)
    #expect(deli.state.rack == [3, 4, 5, 1])
    #expect(deli.state.tickets.map(\.number) == [2])
    let second = try deli.send(.serve)
    #expect(deli.state.rack == [3, 4, 5, 1, 2])
    #expect(deli.state.tickets.isEmpty)
    #expect(first == [.sandwich(value: .init(number: 1, item: .blt))])
    #expect(second == [.sandwich(value: .init(number: 2, item: .grilledCheese))])
    print("BEGIN fifo")
    for event in yours + mine {
        if case .buzzer(let buzzer) = event {
            print("Buzzer \(buzzer.number)  \(buzzer.item)")
        }
    }
    print("Kitchen queue: \(queue.map(\.number))")
    for event in first + second {
        if case .sandwich(let sandwich) = event {
            print("Sandwich \(sandwich.number)  \(sandwich.item)")
        }
    }
    print("END fifo")
}
