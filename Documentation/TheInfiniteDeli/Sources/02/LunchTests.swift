@testable import DeliMenu
import SwiftTLA
import SwiftTLATesting
import Testing
import os

@Test func lunchForTwo() throws {
    var checked = 0
    for yours in OneEmployee.MenuItem.allCases {
        for mine in OneEmployee.MenuItem.allCases {
            var deli = try OneEmployee.Machine.makeMachine()
            let first = try deli.send(.pay(item: yours))
            let second = try deli.send(.pay(item: mine))
            #expect(first == [.buzzer(value: .init(number: 1, item: yours)),
                              .sandwich(value: .init(number: 1, item: yours))])
            #expect(second == [.buzzer(value: .init(number: 2, item: mine)),
                               .sandwich(value: .init(number: 2, item: mine))])
            if yours == .blt && mine == .grilledCheese {
                print("BEGIN lunch")
                for event in first + second {
                    switch event {
                    case .buzzer(let buzzer): print("Buzzer \(buzzer.number)  \(buzzer.item)")
                    case .sandwich(let s): print("Sandwich \(s.number)  \(s.item)")
                    }
                }
            }
            checked += 1
        }
    }
    #expect(checked == 16)
    print("Menu pairs tested: \(checked)\nEND lunch")
}

@Test func twoActors() async throws {
    var overlap = 0
    var shown = false
    for run in 1...100 {
        let log = OSAllocatedUnfairLock(initialState: [Counter]())
        let deli = try await Deli.Machine.Actor { output, _, _ in
            log.withLock { $0.append(output) }
        }
        async let yours: Void = deli.send(.pay(item: .blt))
        async let mine: Void = deli.send(.pay(item: .grilledCheese))
        _ = try await (yours, mine)
        try await deli.settle()

        let events = log.withLock { $0 }
        let buzzers = events.compactMap { event -> Buzzer? in
            if case .buzzer(let buzzer) = event { return buzzer }
            return nil
        }
        #expect(buzzers.map(\.number) == [1, 2])
        #expect(Set(buzzers.map(\.item)) == [.blt, .grilledCheese])
        try verify(events, count: 2)
        if events.count == 4, case .buzzer = events[1] {
            overlap += 1
            if !shown, buzzers[0].item == .blt {
                print("BEGIN actor\nRun \(run)")
                show(events)
                print("END actor")
                shown = true
            }
        }
    }
    print("BEGIN runs")
    print("Both buzzers before the first sandwich: \(overlap) of 100")
    print("END runs")
}

private func show(_ events: [Counter]) {
    for event in events {
        switch event {
        case .buzzer(let buzzer): print("Buzzer \(buzzer.number)  \(buzzer.item)")
        case .sandwich(let s): print("Sandwich \(s.number)  \(s.item)")
        }
    }
}

private func verify(_ events: [Counter], count: Int) throws {
    var rack = Set(1...5)
    var waiting: [Buzzer] = []
    var orders = 0
    for event in events {
        switch event {
        case .buzzer(let buzzer):
            try #require(rack.remove(buzzer.number) != nil)
            #expect(buzzer.number == orders % 5 + 1)
            waiting.append(buzzer)
            orders += 1
        case .sandwich(let sandwich):
            let buzzer = try #require(waiting.first)
            #expect(sandwich.number == buzzer.number)
            #expect(sandwich.item == buzzer.item)
            waiting.removeFirst()
            rack.insert(buzzer.number)
        }
    }
    #expect(orders == count)
    #expect(waiting.isEmpty)
    #expect(rack == Set(1...5))
}

@Test func lunchRush() async throws {
    let log = OSAllocatedUnfairLock(initialState: [Counter]())
    let deli = try await Deli.Machine.Actor { output, _, _ in
        log.withLock { $0.append(output) }
    }
    for start in stride(from: 0, to: 150, by: 5) {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in start..<(start + 5) {
                let item = MenuItem.allCases[index % 4]
                group.addTask { try await deli.send(.pay(item: item)) }
            }
            try await group.waitForAll()
        }
        try await deli.settle()
    }
    let events = log.withLock { $0 }
    try verify(events, count: 150)
    let buzzers = events.compactMap { event -> Buzzer? in
        if case .buzzer(let buzzer) = event { return buzzer }
        return nil
    }
    for (index, item) in MenuItem.allCases.enumerated() {
        #expect(buzzers.filter { $0.item == item }.count == (index < 2 ? 38 : 37))
    }
    let state = try await deli.model
    #expect(state.waiting == 0)
    print("BEGIN rush")
    show(events)
    print("Orders: \(buzzers.count)")
    print("Sandwiches: \(events.count - buzzers.count)")
    print("Waiting: \(state.waiting)")
    print("END rush")
}

@Test func countLunchStates() {
    var menus = 1
    var total = 0
    for waiting in 0...5 {
        var positions = 0
        for inbox in 0...waiting {
            for grill in 0...(waiting - inbox) {
                let made = waiting - inbox - grill
                // Anywhere from zero to all of the finished sandwiches can be on the counter.
                positions += made + 1
            }
        }
        let states = menus * positions * 5
        print("\(waiting) waiting  \(menus) menus  \(positions) positions  \(states) states")
        total += states
        menus *= MenuItem.allCases.count
    }
    #expect(total == 338_805)
}
