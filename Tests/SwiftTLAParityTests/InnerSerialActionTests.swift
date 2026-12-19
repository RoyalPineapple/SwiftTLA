import PortTestScope
import PortRegistry
import SwiftTLA
import Testing
@testable import UpstreamPorts

@Suite(PublishedPortsScope())
struct InnerSerialActionTests {
    @Test("Issuing a request extends the order using the newly queued operation")
    func seesNewlyQueuedOperation() throws {
        let scenario = try InnerSerialChecks.upstream.request
        var firstIssued = try #require(scenario.initialMachines().first)
        let write = InnerSerialModel.RegisterValue(adr: .a1, val: .v1, op: "Wr")
        try firstIssued.send(.issueRequest(proc: .p1, req: write, reg: .r1))
        #expect(firstIssued.state.operationQueues[.p1]?.count == 1)
        #expect(firstIssued.state.operationOrder.isEmpty)

        let secondIssued = try firstIssued.successors(for: .issueRequest(proc: .p2, req: write, reg: .r1))
        let first = InnerSerialModel.OperationID(proc: .p1, idx: 1)
        let second = InnerSerialModel.OperationID(proc: .p2, idx: 1)
        let expected: Set<Set<[InnerSerialModel.OperationID]>> = [[], [[first, second]], [[second, first]]]
        #expect(Set(secondIssued.map(\.state.operationOrder)) == expected)
        #expect(secondIssued.allSatisfy { $0.state.operationQueues[.p2]?.count == 1 })
    }
}
