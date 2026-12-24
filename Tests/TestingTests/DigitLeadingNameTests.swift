import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

/// TLA+ names may start with a digit when they hold a letter, as upstream's `2avSent` does.
@TLAModel
public struct DigitLeadingNames {
    @TLAName("2avSent") public private(set) var twoAVSent: Set<Int> = []

    @TLAName("1cSend") @Action public mutating func send() throws {
        try #when(twoAVSent.isEmpty)
        twoAVSent.insert(1)
    }

    @TLAName("2avBounded") @Invariant var bounded: Bool { twoAVSent.count <= 1 }
}

@Suite("A TLA+ name may start with a digit")
struct DigitLeadingNameTests {
    @Test("a variable, an action and an invariant keep names like 2avSent")
    func checks() async throws {
        let report = try await #check(DigitLeadingNames.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 2)
    }
}
