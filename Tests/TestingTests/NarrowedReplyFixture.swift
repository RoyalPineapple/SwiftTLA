import SwiftTLA
import SwiftTLAMacros

/// A reply type whose `allCases` lists only `.yes`, written in an extension. Where the SwiftTLAGate plugin runs, the
/// build refuses it at the extension, so it lives here, in a target without the gate. A `#check` of it then fails for
/// want of a gate record. The macro still writes out the cases the enum declares, so the running model's actor stops
/// on no reply the enum declares.
@TLAModel
struct NarrowedReply {
    protocol Oracle: Sendable {
        func ask() async -> Answer
    }

    enum Answer: Hashable, Sendable, CaseIterable { case yes, no }

    @Service @Fair var oracle: any Oracle
    private(set) var heardNo = false

    @Process private mutating func run() async throws {
        let answer = await oracle.ask()
        try await record(answer)
    }

    @Step private mutating func record(_ answer: Answer) {
        heardNo = answer == .no
    }

    @Reachable var canHearNo: Bool { heardNo }
}

extension NarrowedReply.Answer {
    static var allCases: [Self] { [.yes] }
}
