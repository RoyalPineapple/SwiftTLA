import DeliMenu
import SwiftTLA
import SwiftTLATesting
import Synchronization
import Testing

@Test func earlyPickup() throws {
    var deli = try Deli.Interleaving.makeMachine(configuration: .init(menu: Set(MenuItem.allCases)))
    try deli.step(.order(item: .blt))
    let before = deli.snapshot
    #expect(try !deli.isEnabled(.pickup(number: .one)))
    do {
        try deli.send(.pickup(number: .one))
        Issue.record("Picked up a sandwich before it was ready")
    } catch let error as GeneratedMachineError {
        guard case .noMatchingSuccessor = error else {
            Issue.record("Expected the deli to refuse the pickup, got \(error)")
            return
        }
        print("BEGIN refusal\n\(error)\nEND refusal")
    }
    #expect(deli.snapshot == before)
    let events = try deli.send(.order(item: .grilledCheese))
    #expect(events.contains(.ready(number: .one)))
    #expect(try deli.send(.pickup(number: .one)) == [.sandwich(item: .blt)])
    #expect(try !deli.isEnabled(.pickup(number: .one)))
}

@Test func reversePickup() async throws {
    let events = Mutex([Deli.Output]())
    let deli = try await Deli.Interleaving.Actor(configuration: .init(menu: Set(MenuItem.allCases))) {
        output, _, _ in events.withLock { $0.append(output) }
    }
    try await deli.send(.order(item: .blt))
    try await deli.send(.order(item: .grilledCheese))
    try await deli.settle()
    try await deli.send(.pickup(number: .two))
    let counter = try await deli.model.counter
    #expect(counter.toGoWindow == [Counter.Bag(number: .one, ordered: .blt, contents: .blt)])
    #expect(counter.rack == [.two, .three])
    try await deli.send(.pickup(number: .one))
    try await deli.settle()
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
    var deli = try Deli.Interleaving.makeMachine(configuration: .init(menu: [.blt]))
    for _ in Buzzer.allCases { _ = try deli.send(.order(item: .blt)) }
    _ = try deli.send(.pickup(number: .two))
    _ = try deli.send(.pickup(number: .three))
    #expect(try deli.send(.order(item: .blt)).first == .buzzer(number: .three))
    #expect(try deli.send(.order(item: .blt)).first == .buzzer(number: .two))
    print("BEGIN stack\nBack: 2, then 3\nOut: 3, then 2\nEND stack")
}
