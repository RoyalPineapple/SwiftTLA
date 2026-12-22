@testable import DeliMenu
import SwiftTLA
import SwiftTLATesting
import Testing
import os

actor Till {
    let deli: Deli.Machine.Actor

    init(_ deli: Deli.Machine.Actor) { self.deli = deli }

    func pay(_ item: MenuItem) async throws {
        try await deli.send(.pay(item: item))
    }
}

actor Kitchen {
    let deli: Deli.Machine.Actor

    init(_ deli: Deli.Machine.Actor) { self.deli = deli }

    func prepare() async throws {
        try await deli.send(.prepare)
    }
}

private func label(_ output: Counter) -> String {
    switch output {
    case .buzzer(let buzzer): "Buzzer \(buzzer.number)  \(buzzer.item)"
    case .soldOut(let item): "Sold out   \(item)"
    case .call(let number, let sandwich): "Called  \(number)  \(sandwich.item)"
    }
}

@Test func sixthCustomer() async throws {
    let rows = OSAllocatedUnfairLock(initialState: [String]())
    let deli = try await Deli.Machine.Actor { output, state, _ in
        let hand = state.onHand[.reuben]
        let held = state.reserved[.reuben]
        let free = hand - held
        rows.withLock { $0.append("\(label(output))   \(hand)   \(held)   \(free)") }
    }
    let till = Till(deli)
    let kitchen = Kitchen(deli)
    for _ in 1...5 { try await till.pay(.reuben) }
    try await kitchen.prepare()
    try await till.pay(.reuben)

    let mid = try await deli.model
    #expect(mid.rack == [1])
    #expect(mid.paid[.reuben] == 5)
    #expect(mid.onHand[.reuben] == 4)
    #expect(mid.reserved[.reuben] == 4)
    #expect(mid.buzzers.map(\.number) == [2, 3, 4, 5])

    try await till.pay(.blt)
    for _ in 1...5 { try await kitchen.prepare() }
    let end = try await deli.model
    #expect(end.buzzers.isEmpty && end.tickets.isEmpty && end.unclaimed.isEmpty)
    #expect(end.rack == [2, 3, 4, 5, 1])
    #expect(end.onHand[.blt] == 4 && end.onHand[.reuben] == 0)
    #expect(end.reserved.values.allSatisfy { $0 == 0 })
    let lines = rows.withLock { $0 }
    #expect(lines.count == 13)
    #expect(lines[6].hasPrefix("Sold out   reuben"))
    #expect(lines[7].hasPrefix("Buzzer 1  blt"))
    #expect(lines[12].hasPrefix("Called  1  blt"))
    print("BEGIN service\n\(lines.joined(separator: "\n"))\nEND service")
}

@Test func runOut() async throws {
    var deli = try UnreservedDeli.Machine.makeMachine()
    var lines: [String] = []
    func record(_ output: [Counter]) throws {
        let single = try #require(output.first)
        let hand = deli.state.onHand[.reuben]
        let paid = deli.state.paid[.reuben]
        lines.append("\(label(single))   \(hand)   \(paid)   \(deli.state.buzzers.count)")
    }
    for _ in 1...5 { try record(deli.send(.pay(item: .reuben))) }
    try record(deli.send(.prepare))
    try record(deli.send(.pay(item: .reuben)))
    #expect(deli.state.paid[.reuben] == 6)
    for _ in 1...4 { try record(deli.send(.prepare)) }
    #expect(deli.state.buzzers.count == 1)
    #expect(deli.state.buzzers.first?.number == 1)
    let canPrepare = try deli.isEnabled(.prepare)
    #expect(!canPrepare)
    lines.append("Kitchen can prepare the next ticket: \(canPrepare)")
    print("BEGIN stuck\n\(lines.joined(separator: "\n"))\nEND stuck")
}

@Test func allTwenty() async throws {
    let events = OSAllocatedUnfairLock(initialState: [Counter]())
    let deli = try await Deli.Machine.Actor { output, _, _ in
        events.withLock { $0.append(output) }
    }
    let till = Till(deli)
    let kitchen = Kitchen(deli)
    for _ in 1...6 {
        for item in MenuItem.allCases { try await till.pay(item) }
        while try await !deli.model.tickets.isEmpty { try await kitchen.prepare() }
    }
    var buzzers: [Buzzer] = []
    var served: [Sandwich] = []
    var refused: [MenuItem] = []
    for output in events.withLock({ $0 }) {
        switch output {
        case .buzzer(let buzzer): buzzers.append(buzzer)
        case .soldOut(let item): refused.append(item)
        case .call(let number, let sandwich):
            #expect(number == sandwich.number)
            try #require(served.count < buzzers.count)
            let expected = buzzers[served.count]
            #expect(expected.number == sandwich.number && expected.item == sandwich.item)
            served.append(sandwich)
        }
    }
    #expect(refused == MenuItem.allCases)
    let state = try await deli.model
    #expect(state.buzzers.isEmpty && state.unclaimed.isEmpty)
    #expect(state.rack == [1, 2, 3, 4, 5])
    var lines: [String] = []
    for item in MenuItem.allCases {
        let paid = buzzers.filter { $0.item == item }.count
        let made = served.filter { $0.item == item }.count
        let no = refused.filter { $0 == item }.count
        let left = state.onHand[item]
        #expect(paid == 5 && made == 5 && no == 1 && left == 0)
        lines.append("\(item)  paid \(paid)  served \(made)  refused \(no)  left \(left)")
    }
    print("BEGIN menu\n\(lines.joined(separator: "\n"))\nEND menu")
}

@Test func fourWaiting() throws {
    for item in [MenuItem.reuben, .blt] {
        var deli = try Deli.Machine.makeMachine()
        try deli.send(.pay(item: .reuben))
        for _ in 1...4 { try deli.send(.pay(item: item)) }
        #expect(try !deli.isEnabled(.pay(item: .reuben)))
        try deli.send(.prepare)
        let state = deli.state
        #expect(state.tickets.count == 4)
        #expect(state.onHand[.reuben] == 4)
        #expect(state.onHand.values.reduce(0, +) == 19)
        let result = try deli.send(.pay(item: .reuben))
        if item == .reuben {
            #expect(result == [.soldOut(item: .reuben)])
        } else {
            #expect(result == [.buzzer(value: .init(number: 1, item: .reuben))])
        }
        let answer = try #require(result.first)
        print("Four \(item) tickets, four Reubens on hand  \(label(answer))")
    }
}
