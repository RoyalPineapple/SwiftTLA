import DeliMenu
import SwiftTLA
import SwiftTLATesting
import Synchronization
import Testing

@Test func oneReubenLeft() async throws {
    var soldOut = 0
    var restocked = 0
    var sample: [Till.Counter] = []
    for run in 1...100 {
        let events = Mutex([Till.Counter]())
        let till = try await Till.Machine.Actor(configuration: .init(menu: [.reuben])) {
            output, _, _ in events.withLock { $0.append(output) }
        }
        try await till.send(.order(item: .reuben))
        try await till.send(.order(item: .reuben))
        try await till.settle()
        let heard = events.withLock { $0 }
        #expect(heard.first == .buzzer(number: .one))
        if heard.contains(.soldOut(item: .reuben)) {
            soldOut += 1
        } else {
            #expect(heard.contains(.buzzer(number: .two)))
            restocked += 1
        }
        if run == 1 { sample = heard }
    }
    print("BEGIN service")
    for event in sample { print(event) }
    print("Second Reuben: sorry \(soldOut) times, van got there first \(restocked) times")
    print("END service")
}
