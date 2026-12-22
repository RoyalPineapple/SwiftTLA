import DeliMenu
import SwiftTLATesting
import Testing

@Test func numberCheck() async throws {
    var failure: CheckReport?
    await withKnownIssue {
        failure = try await #check(PileTill.self, configuration: .init(buzzerCount: 5, menu: [.blt, .grilledCheese]))
    }
    let bad = try #require(failure)
    #expect(bad.claims.values.contains(.violated))
    print("BEGIN number\n\(bad)\nEND number")
}

@Test func fillingCheck() async throws {
    let bad = try await #check(MixedTill.self, configuration: .init(buzzerCount: 5, menu: [.blt, .grilledCheese]),
                               claims: \.rightSandwich, failing: \.rightSandwich)
    print("BEGIN mixed\n\(bad)\nEND mixed")
}

@Test func stillWaiting() async throws {
    let report = try await #check(PatientTill.self, configuration: .init(buzzerCount: 3, menu: [.blt]),
                                  claims: \.lunchReady)
    #expect(report.outcome == .held)
    print("BEGIN prepared\n\(report)\nEND prepared")
    let bad = try await #check(PatientTill.self, configuration: .init(buzzerCount: 3, menu: [.blt]),
                               claims: \.buzzer1Returns, failing: \.buzzer1Returns)
    print("BEGIN waiting\n\(bad)\nEND waiting")
}
