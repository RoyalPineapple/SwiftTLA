@testable import DeliMenu
import SwiftTLA
import SwiftTLATesting
import Testing
import os

@Test func oneAtATime() async throws {
    let log = OSAllocatedUnfairLock(initialState: [Counter]())
    let deli = try await Deli.Machine.Actor { output, _, _ in
        log.withLock { $0.append(output) }
    }
    for index in 0..<150 {
        let item = MenuItem.allCases[index % 4]
        try await deli.send(.pay(item: item))
        try await deli.settle()
        let number = index % 5 + 1
        let events = log.withLock { $0.suffix(2) }
        #expect(events.count == 2)
        #expect(events.first == .buzzer(value: .init(number: number, item: item)))
        #expect(events.last == .sandwich(value: .init(number: number, item: item)))
        #expect(log.withLock { $0.count } == (index + 1) * 2)
    }
    let events = log.withLock { $0 }
    print("BEGIN single")
    for event in events.prefix(4) {
        switch event {
        case .buzzer(let buzzer): print("Buzzer \(buzzer.number)  \(buzzer.item)")
        case .sandwich(let s): print("Sandwich \(s.number)  \(s.item)")
        }
    }
    print("Orders checked one at a time: \(events.count / 2)")
    print("END single")
}
