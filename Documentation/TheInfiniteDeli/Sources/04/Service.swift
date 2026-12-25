import DeliMenu
import SwiftTLA
import SwiftTLATesting
import Synchronization
import Testing

@Test func lunchHour() async throws {
    let events = Mutex([Street.Output]())
    let street = try await Street.Machine.Actor(configuration: .init(menu: [.reuben])) {
        output, _, _ in events.withLock { $0.append(output) }
    }
    for _ in 1...10 {
        try await street.send(.walkIn(id: MemberID<Customer>(), wants: .reuben, attention: Int.random(in: 0...1)))
    }
    var called = 0
    while called < 10 {
        try await street.settle()
        if (try? await street.send(.nextPlease)) != nil { called += 1 }
    }
    try await street.settle()
    let fed = events.withLock { $0.filter { $0 == .fed(item: .reuben) }.count }
    let turnedAway = events.withLock { $0.filter { $0 == .turnedAway(item: .reuben) }.count }
    #expect(fed + turnedAway == 10)
    print("BEGIN lunch")
    print("Ten customers: \(fed) ate a Reuben, \(turnedAway) heard \"86\"")
    print("END lunch")
}
