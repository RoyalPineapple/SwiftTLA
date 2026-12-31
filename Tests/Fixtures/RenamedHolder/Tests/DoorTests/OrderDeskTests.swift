@testable import DoorClient
import RelayKit
import SwiftTLA
import SwiftTLATesting
import Testing

@Test func orderDeskUsesTheImportedQueue() async throws {
    var desk = OrderDesk()
    try desk.step(.order(dish: .soup))
    try desk.step(.order(dish: .salad))
    #expect(throws: Refusal(reason: "full")) { try desk.step(.order(dish: .soup)) }
    try desk.step(.serve)
    #expect(desk.served == [.soup])
    #expect(desk.orders.pending == [true])

    // For lengths 0...2 and 0...3 there are 7 and 15 possible sequences.
    // Every pair is reachable by serving first, then filling the queue.
    let starts = try _CheckedSubject<OrderDesk>.initialMachines()
    var stack = starts
    var reached = Set<_CheckedSubject<OrderDesk>>()
    while let row = stack.popLast() {
        guard reached.insert(row.snapshot).inserted else { continue }
        stack += try row.successors().map(\.machine)
    }
    #expect(reached.count == 105)
    let report = try await #check(OrderDesk.self, maximumStates: 106)
    #expect(report.outcome == .held)
    #expect(report.distinctStates == 105)
}
