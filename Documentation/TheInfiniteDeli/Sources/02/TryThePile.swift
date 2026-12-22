import DeliMenu
import SwiftTLA
import SwiftTLATesting
import Testing
import os

@Test func tryThePile() async throws {
    var overlap = 0
    var outOfOrder = 0
    var wrong = 0
    var sample = ""
    for run in 1...100 {
        let log = OSAllocatedUnfairLock(initialState: [PileCounter]())
        let deli = try await PileDeli.Machine.Actor { output, _, _ in
            log.withLock { $0.append(output) }
        }
        async let yours: Void = deli.send(.pay(item: .blt))
        async let mine: Void = deli.send(.pay(item: .grilledCheese))
        _ = try await (yours, mine)
        try await deli.settle()

        let events = log.withLock { $0 }
        try #require(events.count == 4)
        var buzzers: [Buzzer] = []
        var sandwiches: [Sandwich] = []
        var lines: [String] = []
        for event in events {
            switch event {
            case .buzzer(let buzzer):
                buzzers.append(buzzer)
                lines.append("Buzzer \(buzzer.number)  \(buzzer.item)")
            case .sandwich(let sandwich):
                sandwiches.append(sandwich)
                lines.append("Sandwich \(sandwich.number)  \(sandwich.item)")
            }
        }
        #expect(buzzers.map(\.number) == [1, 2])
        #expect(Set(buzzers.map(\.item)) == [.blt, .grilledCheese])
        try #require(sandwiches.count == 2 && buzzers.count == 2)
        if case .buzzer = events[1] { overlap += 1 }
        if sandwiches.map(\.number) != buzzers.map(\.number) { outOfOrder += 1 }
        if sandwiches.contains(where: { sandwich in
            buzzers.first { $0.number == sandwich.number }?.item != sandwich.item
        }) { wrong += 1 }
        if run == 1 { sample = lines.joined(separator: "\n") }
    }
    print("BEGIN trials")
    print("Run 1\n\(sample)")
    print("Both buzzers before the first sandwich: \(overlap) of 100")
    print("Lunches served out of order: \(outOfOrder) of 100")
    print("Lunches with the wrong filling: \(wrong) of 100")
    print("END trials")
}
