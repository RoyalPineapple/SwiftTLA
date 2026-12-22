import DeliMenu
import SwiftTLA
import SwiftTLATesting
import Synchronization
import Testing

@Test func earlyPickup() throws {
    var till = try Till.Machine.makeMachine(configuration: .init(buzzerCount: 5, menu: Set(MenuItem.allCases)))
    try till.step(.order(item: .blt))
    let before = till.snapshot
    #expect(try !till.isEnabled(.pickup(number: 1)))
    do {
        try till.send(.pickup(number: 1))
        Issue.record("Picked up a sandwich before it was ready")
    } catch let error as GeneratedMachineError {
        #expect(error == .noMatchingSuccessor)
        print("BEGIN refusal\n\(error)\nEND refusal")
    }
    #expect(till.snapshot == before)
    let events = try till.send(.order(item: .grilledCheese))
    #expect(events.contains(.ready(number: 1)))
    #expect(try till.send(.pickup(number: 1)) == [.sandwich(item: .blt)])
    #expect(try !till.isEnabled(.pickup(number: 1)))
}

@Test func reversePickup() async throws {
    let events = Mutex([Counter]())
    let till = try await Till.Machine.Actor(configuration: .init(buzzerCount: 5, menu: Set(MenuItem.allCases))) {
        output, _, _ in events.withLock { $0.append(output) }
    }
    try await till.send(.order(item: .blt))
    try await till.send(.order(item: .grilledCheese))
    try await till.settle()
    try await till.send(.pickup(number: 2))
    let counter = try await till.model
    #expect(counter.ready[1] == .sandwich(item: .blt))
    #expect(counter.rack == [2, 3, 4, 5])
    try await till.send(.pickup(number: 1))
    try await till.settle()
    let trace = events.withLock { $0 }
    let buzzers = trace.compactMap { event -> Int? in
        if case .buzzer(let number) = event { return number }
        return nil
    }
    let calls = trace.compactMap { event -> Int? in
        if case .ready(let number) = event { return number }
        return nil
    }
    #expect(buzzers == [1, 2])
    #expect(calls == [1, 2])
    #expect(Array(trace.suffix(2)) == [.sandwich(item: .grilledCheese), .sandwich(item: .blt)])
    #expect(trace.count == 6)
    print("BEGIN reverse")
    for event in trace { print(event) }
    print("END reverse")
}
