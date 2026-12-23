import DeliMenu
import SwiftTLA
import SwiftTLATesting
import Synchronization
import Testing

@Test func earlyPickup() throws {
    var till = try Deli.Machine.makeMachine(configuration: .init(menu: Set(MenuItem.allCases)))
    try till.step(.order(item: .blt))
    let before = till.snapshot
    #expect(try !till.isEnabled(.pickup(number: .one)))
    do {
        try till.send(.pickup(number: .one))
        Issue.record("Picked up a sandwich before it was ready")
    } catch let error as GeneratedMachineError {
        guard case .noMatchingSuccessor = error else {
            Issue.record("Expected the till to refuse the pickup, got \(error)")
            return
        }
        print("BEGIN refusal\n\(error)\nEND refusal")
    }
    #expect(till.snapshot == before)
    let events = try till.send(.order(item: .grilledCheese))
    #expect(events.contains(.ready(number: .one)))
    #expect(try till.send(.pickup(number: .one)) == [.sandwich(item: .blt)])
    #expect(try !till.isEnabled(.pickup(number: .one)))
}

@Test func reversePickup() async throws {
    let events = Mutex([Deli.Output]())
    let till = try await Deli.Machine.Actor(configuration: .init(menu: Set(MenuItem.allCases))) {
        output, _, _ in events.withLock { $0.append(output) }
    }
    try await till.send(.order(item: .blt))
    try await till.send(.order(item: .grilledCheese))
    try await till.settle()
    try await till.send(.pickup(number: .two))
    let counter = try await till.model.counter
    #expect(counter.toGoWindow == [Counter.Bag(number: .one, ordered: .blt, contents: .blt)])
    #expect(counter.rack == [.two, .three, .four, .five])
    try await till.send(.pickup(number: .one))
    try await till.settle()
    let trace = events.withLock { $0 }
    let buzzers = trace.compactMap { event -> Buzzer? in
        if case .buzzer(let number) = event { return number }
        return nil
    }
    let calls = trace.compactMap { event -> Buzzer? in
        if case .ready(let number) = event { return number }
        return nil
    }
    #expect(buzzers == [.one, .two])
    #expect(calls == [.one, .two])
    #expect(Array(trace.suffix(2)) == [.sandwich(item: .grilledCheese), .sandwich(item: .blt)])
    #expect(trace.count == 6)
    print("BEGIN reverse")
    for event in trace { print(event) }
    print("END reverse")
}

@Test func lastBackFirstOut() throws {
    var till = try Deli.Machine.makeMachine(configuration: .init(menu: [.blt]))
    for _ in Buzzer.allCases { _ = try till.send(.order(item: .blt)) }
    _ = try till.send(.pickup(number: .two))
    _ = try till.send(.pickup(number: .five))
    #expect(try till.send(.order(item: .blt)).first == .buzzer(number: .five))
    #expect(try till.send(.order(item: .blt)).first == .buzzer(number: .two))
    print("BEGIN stack\nBack: 2, then 5\nOut: 5, then 2\nEND stack")
}
