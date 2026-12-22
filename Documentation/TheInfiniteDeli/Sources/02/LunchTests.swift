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
            #expect(first == [.receipt(value: .init(number: 1, item: yours)),
                              .sandwich(value: .init(number: 1, item: yours))])
            #expect(second == [.receipt(value: .init(number: 2, item: mine)),
                               .sandwich(value: .init(number: 2, item: mine))])
            if yours == .blt && mine == .grilledCheese {
                print("BEGIN lunch")
                for event in first + second {
                    switch event {
                    case .receipt(let r): print("Receipt \(r.number)  \(r.item)")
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
        let receipts = events.compactMap { event -> Receipt? in
            if case .receipt(let r) = event { return r }
            return nil
        }
        #expect(receipts.map(\.number) == [1, 2])
        #expect(Set(receipts.map(\.item)) == [.blt, .grilledCheese])
        try verify(events, count: 2)
        if events.count == 4, case .receipt = events[1] {
            overlap += 1
            if !shown, receipts[0].item == .blt {
                print("BEGIN actor\nRun \(run)")
                show(events)
                print("END actor")
                shown = true
            }
        }
    }
    print("BEGIN runs")
    print("Both receipts before the first sandwich: \(overlap) of 100")
    print("END runs")
}

private func show(_ events: [Counter]) {
    for event in events {
        switch event {
        case .receipt(let r): print("Receipt \(r.number)  \(r.item)")
        case .sandwich(let s): print("Sandwich \(s.number)  \(s.item)")
        }
    }
}

private func verify(_ events: [Counter], count: Int) throws {
    var receipts: [Receipt] = []
    var served = 0
    for event in events {
        switch event {
        case .receipt(let receipt):
            #expect(receipt.number == receipts.count % 5 + 1)
            receipts.append(receipt)
        case .sandwich(let sandwich):
            try #require(served < receipts.count)
            #expect(sandwich.number == receipts[served].number)
            #expect(sandwich.item == receipts[served].item)
            served += 1
        }
    }
    #expect(receipts.count == count)
    #expect(served == count)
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
    let receipts = events.compactMap { event -> Receipt? in
        if case .receipt(let r) = event { return r }
        return nil
    }
    for (index, item) in MenuItem.allCases.enumerated() {
        #expect(receipts.filter { $0.item == item }.count == (index < 2 ? 38 : 37))
    }
    let state = try await deli.model
    #expect(state.waiting == 0)
    print("BEGIN rush")
    show(events)
    print("Receipts: \(receipts.count)")
    print("Sandwiches: \(events.count - receipts.count)")
    print("Waiting: \(state.waiting)")
    print("END rush")
}
