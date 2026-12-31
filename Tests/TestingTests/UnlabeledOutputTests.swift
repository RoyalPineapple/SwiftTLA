@testable import CheckFixtures
@testable import SwiftTLA
import SwiftTLATesting
import Testing

/// An output case may carry its values without labels, as an ordinary Swift enum case does.
struct UnlabeledOutputTests {
    @Test("Unlabeled outputs reach an owned holder and a linked one")
    func unlabeledOutputsAreHandled() async throws {
        let report = try await #check(UnlabeledLog.self)
        #expect(report.trace == nil, "\(report)")
    }

    @Test("The app sends an unlabeled output and the holder takes it")
    func theAppTakesAnUnlabeledOutput() throws {
        var machine = try _CheckedSubject<UnlabeledLog>(configuredWith: .init())
        _ = try machine.send(.sample)
        _ = try machine.send(.sample)
        #expect(try machine._liveState.last == 2)
        #expect(try machine._liveState.full)
    }
}
