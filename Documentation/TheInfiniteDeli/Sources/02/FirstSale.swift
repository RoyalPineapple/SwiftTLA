import SwiftTLA
import SwiftTLATesting
import Testing

@Test func firstSale() throws {
    var deli = try ManualDeli.Machine.makeMachine()
    let payment = try deli.send(.pay(item: .blt))
    let kitchen = deli.state
    #expect(payment == [.receipt(value: .init(number: 1, item: .blt))])
    #expect(kitchen.tickets == [ManualDeli.Ticket(number: 1, item: .blt)])
    #expect(kitchen.tickets.count == 1)
    #expect(kitchen.nowServing == 0)
    guard case .receipt(let receipt) = payment.first else {
        Issue.record("Missing receipt")
        return
    }

    let pickup = try deli.send(.serve)
    let after = deli.state
    #expect(pickup == [.sandwich(value: .init(number: 1, item: .blt))])
    #expect(after.tickets.count == 0)
    #expect(after.nowServing == receipt.number)
    guard case .sandwich(let sandwich) = pickup.first else {
        Issue.record("Missing sandwich")
        return
    }

    print("BEGIN sale")
    print("Receipt \(receipt.number)  \(receipt.item)")
    print("Kitchen ticket \(kitchen.tickets[0].number)  \(kitchen.tickets[0].item)")
    print("Waiting \(kitchen.tickets.count)  Now serving \(kitchen.nowServing)")
    print("Sandwich \(sandwich.number)  \(sandwich.item)")
    print("Waiting \(after.tickets.count)  Now serving \(after.nowServing)")
    print("END sale")
}

@Test func twoWaiting() throws {
    var deli = try ManualDeli.Machine.makeMachine()
    let yours = try deli.send(.pay(item: .blt))
    let mine = try deli.send(.pay(item: .grilledCheese))
    let queue = deli.state.tickets
    #expect(queue.map(\.number) == [1, 2])
    #expect(queue.map(\.item) == [.blt, .grilledCheese])
    #expect(deli.state.nowServing == 0)

    let first = try deli.send(.serve)
    #expect(deli.state.nowServing == 1)
    #expect(deli.state.tickets.map(\.number) == [2])
    let second = try deli.send(.serve)
    #expect(deli.state.nowServing == 2)
    #expect(deli.state.tickets.isEmpty)
    #expect(first == [.sandwich(value: .init(number: 1, item: .blt))])
    #expect(second == [.sandwich(value: .init(number: 2, item: .grilledCheese))])
    print("BEGIN fifo")
    for event in yours + mine {
        if case .receipt(let receipt) = event {
            print("Receipt \(receipt.number)  \(receipt.item)")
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
