import Foundation
import SwiftTLA
import SwiftTLAMacros
import Testing

/// The phone, device and server of the wiring proposal, written by hand as one model: the state of each member, one
/// queue for each wire, an action for each outside input and an action for each delivery. No message carries a value,
/// so a queue is the count of its messages. A system made from three wired models must reach exactly these states.
@TLAModel
struct PairingByHand {
    enum PhoneState: String, CaseIterable { case idle, waiting, paired }
    enum DeviceState: String, CaseIterable { case free, checking, bound }

    private(set) var phone: PhoneState = .idle
    private(set) var device: DeviceState = .free
    private(set) var blocked = false
    private(set) var pairRequests = 0
    private(set) var checks = 0
    private(set) var allowances = 0
    private(set) var denials = 0
    private(set) var acceptances = 0
    private(set) var refusals = 0

    /// Outside input of the phone.
    @Action mutating func tapPair() throws {
        try #when(phone == .idle)
        phone = .waiting
        pairRequests += 1
    }

    /// Outside input of the server.
    @Action mutating func block() {
        blocked = true
    }

    @Action mutating func deliverPairRequest() throws {
        try #when(pairRequests > 0)
        try #when(device == .free)
        pairRequests -= 1
        device = .checking
        checks += 1
    }

    @Action mutating func deliverCheckAllowed() throws {
        try #when(checks > 0)
        try #when(!blocked)
        checks -= 1
        allowances += 1
    }

    @Action mutating func deliverCheckDenied() throws {
        try #when(checks > 0)
        try #when(blocked)
        checks -= 1
        denials += 1
    }

    @Action mutating func deliverAllowed() throws {
        try #when(allowances > 0)
        try #when(device == .checking)
        allowances -= 1
        device = .bound
        acceptances += 1
    }

    @Action mutating func deliverDenied() throws {
        try #when(denials > 0)
        try #when(device == .checking)
        denials -= 1
        device = .free
        refusals += 1
    }

    @Action mutating func deliverAccepted() throws {
        try #when(acceptances > 0)
        try #when(phone == .waiting)
        acceptances -= 1
        phone = .paired
    }

    @Action mutating func deliverRefused() throws {
        try #when(refusals > 0)
        try #when(phone == .waiting)
        refusals -= 1
        phone = .idle
    }

    @Invariant var pairedMeansBound: Bool {
        phone != .paired || device == .bound
    }

    @Invariant var oneMessageAtMost: Bool {
        pairRequests + checks + allowances + denials + acceptances + refusals <= 1
    }
}

struct WiredSystemByHandTests {
    @Test("The hand-written pairing system is small and keeps its claims")
    func handWrittenSystemIsSmall() throws {
        typealias Machine = PairingByHand.Machine
        let report = try Machine.ValidationScenario.run("pairing", checking: Set(Machine.Property.allCases))
            .checkReport(maximumStates: 100_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        let edges = graph.transitions.values.reduce(0) { $0 + $1.count }
        print("PairingByHand: \(graph.transitions.count) states, \(edges) transitions")
        #expect(graph.transitions.count < 100)
    }
}
