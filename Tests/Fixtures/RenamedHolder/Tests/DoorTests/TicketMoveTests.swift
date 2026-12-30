@testable import DoorClient
import RelayKit
import SwiftTLA
import Testing

@Test func privateMoveHelpersReadThePostedHeadAndDeliveredReply() throws {
    let start = try TicketTrial.Interleaving.makeMachine(configuration: .init(stock: 2, capacity: 2))
    var posted = start
    try posted.step(.submit(amount: 2, ticket: 1))
    var delivered = posted
    try delivered.step(._inside_room(._inside_self(.deliver)))

    let claims = try start.temporalProperties(checking: [.takesOnlyTheHead])
    guard case .always(let takesHead) = try #require(claims[.takesOnlyTheHead]) else {
        Issue.record("Expected a move predicate for takesOnlyTheHead")
        return
    }
    #expect(try takesHead(start.snapshot, posted.snapshot))
    #expect(try takesHead(posted.snapshot, delivered.snapshot))
    #expect(try !takesHead(delivered.snapshot, posted.snapshot))
    #expect(try !takesHead(start.snapshot, delivered.snapshot))
}
