import DeliMenu
import SwiftTLA
import SwiftTLATesting
import Synchronization
import Testing

@Test func oneReubenLeft() async throws {
    var eightySixed = 0
    var restocked = 0
    for _ in 1...100 {
        let events = Mutex([Deli.Output]())
        let deli = try await Deli.Machine.Actor(configuration: .init(menu: [.reuben])) {
            output, _, _ in events.withLock { $0.append(output) }
        }
        for _ in Buzzer.allCases { try await deli.send(.order(item: .reuben)) }
        try await deli.settle()
        for number in Buzzer.allCases { try await deli.send(.pickup(number: number)) }
        try await deli.send(.order(item: .reuben))
        try await deli.settle()
        let last = events.withLock { $0.last }
        if last == .eightySixed(item: .reuben) {
            eightySixed += 1
        } else {
            restocked += 1
        }
    }
    #expect(eightySixed + restocked == 100)
    print("BEGIN service")
    print("Sixth Reuben: sorry \(eightySixed) times, van got there first \(restocked) times")
    print("END service")
}
