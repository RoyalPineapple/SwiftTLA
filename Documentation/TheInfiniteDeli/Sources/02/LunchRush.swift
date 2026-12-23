import DeliMenu
import SwiftTLA
import SwiftTLATesting
import Synchronization
import Testing

@Test func lunchRush() async throws {
    let events = Mutex([Deli.Output]())
    let deli = try await Deli.Machine.Actor(configuration: .init(menu: Set(MenuItem.allCases))) {
        output, _, _ in events.withLock { $0.append(output) }
    }
    let menu = MenuItem.allCases
    let size = Buzzer.allCases.count
    let pickups: [Buzzer] = [.two, .five, .three, .one, .four]
    var handedOut = Buzzer.allCases
    for start in stride(from: 0, to: 150, by: size) {
        let orders = Buzzer.allCases.indices.map { menu[(start + $0) % menu.count] }
        for item in orders { try await deli.send(.order(item: item)) }
        try await deli.settle()
        let rack = try await deli.model.counter.rack
        #expect(rack.isEmpty)
        for number in pickups { try await deli.send(.pickup(number: number)) }
        try await deli.settle()

        let shift = events.withLock { Array($0.suffix(3 * size)) }
        let buzzers = shift.filter { if case .buzzer = $0 { return true }; return false }
        let calls = shift.filter { if case .ready = $0 { return true }; return false }
        #expect(buzzers == handedOut.map { .buzzer(number: $0) })
        #expect(calls == handedOut.map { .ready(number: $0) })
        #expect(Array(shift.suffix(size)) == pickups.map { number in .sandwich(item: orders[handedOut.firstIndex(of: number)!]) })
        // The rack is a stack: the last buzzer back goes out first.
        handedOut = Array(pickups.reversed())
    }
    let outputs = events.withLock { $0 }
    #expect(outputs.count == 450)
    let rack = try await deli.model.counter.rack
    #expect(rack == Array(pickups.reversed()))
    print("BEGIN rush")
    for event in outputs.prefix(15) { print(event) }
    print("Outputs: \(outputs.count)")
    print("Rack: \(rack.map(\.rawValue))")
    print("END rush")
}
