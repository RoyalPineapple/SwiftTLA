@testable import SwiftTLA
import Testing

struct DeliveryClassificationTests {
    @Test func aServiceOutputIsNotAnotherRequest() throws {
        let start = try _CheckedSubject<T_O1_PNS>(configuredWith: .init())
        let sent = try #require(try start.successors(for: .ring).first)
        let input = try #require(sent.wires.first { $0.carried != nil })
        let received = try #require(try sent.successors(for: input.delivery).first)
        let output = try #require(received.wires.first { $0.carried == nil })
        let delivered = try #require(try received.successors(for: output.delivery).first)
        #expect(try !received._systemModel().ponged)
        #expect(try delivered._systemModel().ponged)
        #expect(delivered.snapshot.queues.allSatisfy { $0.pending.isEmpty })
        #expect(try delivered.successors(for: .ring).isEmpty)
    }
}
