import DeliMenu
import SwiftTLA
import SwiftTLATesting
import Synchronization
import Testing

@Test func lunchRush() async throws {
    let events = Mutex([Counter]())
    let till = try await Till.Machine.Actor(configuration: .init(buzzerCount: 5, menu: Set(MenuItem.allCases))) {
        output, _, _ in events.withLock { $0.append(output) }
    }
    let menu = MenuItem.allCases
    for start in stride(from: 0, to: 150, by: 5) {
        let orders = (0..<5).map { menu[(start + $0) % menu.count] }
        for item in orders { try await till.send(.order(item: item)) }
        try await till.settle()
        let rack = try await till.model.rack
        #expect(rack.isEmpty)
        let pickups = [2, 5, 3, 1, 4]
        for number in pickups { try await till.send(.pickup(number: number)) }
        try await till.settle()

        let shift = events.withLock { Array($0.suffix(15)) }
        let buzzers = shift.filter { if case .buzzer = $0 { return true }; return false }
        let calls = shift.filter { if case .ready = $0 { return true }; return false }
        #expect(buzzers == (1...5).map { .buzzer(number: $0) })
        #expect(calls == (1...5).map { .ready(number: $0) })
        #expect(Array(shift.suffix(5)) == pickups.map { .sandwich(item: orders[$0 - 1]) })
    }
    let outputs = events.withLock { $0 }
    #expect(outputs.count == 450)
    let rack = try await till.model.rack
    #expect(rack == [1, 2, 3, 4, 5])
    print("BEGIN rush")
    for event in outputs.prefix(15) { print(event) }
    print("Outputs: \(outputs.count)")
    print("Rack: \(rack)")
    print("END rush")
}
