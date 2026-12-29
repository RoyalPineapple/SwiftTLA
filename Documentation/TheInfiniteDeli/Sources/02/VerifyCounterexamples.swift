import DeliMenu
import SwiftTLATesting
import Testing

@Test func numberCheck() async throws {
    var failure: CheckReport?
    try await withKnownIssue {
        failure = try await #check(PileDeli.self, configuration: .init(menu: [.blt, .grilledCheese]))
    } matching: { issue in
        issue.comments.contains { $0.rawValue.hasPrefix("PileDeli violated kitchen.firstInFirstOut.") }
    }
    let bad = try #require(failure)
    #expect(bad.outcome == .violated("kitchen.firstInFirstOut"))
    #expect(bad.claims["kitchen.firstInFirstOut"] == .violated)
    print("BEGIN number\n\(bad)\nEND number")
}

@Test func fillingCheck() async throws {
    let bad = try await #check(MixedDeli.self, configuration: .init(menu: [.blt, .grilledCheese]),
                               claims: \.rightSandwich, failing: \.rightSandwich)
    print("BEGIN mixed\n\(bad)\nEND mixed")
}

@Test func stillWaiting() async throws {
    let report = try await #check(PatientDeli.self, configuration: .init(menu: [.blt]),
                                  claims: \.lunchReady)
    #expect(report.outcome == .held)
    print("BEGIN prepared\n\(report)\nEND prepared")
    let bad = try await #check(PatientDeli.self, configuration: .init(menu: [.blt]),
                               claims: \.buzzerOneReturns, failing: \.buzzerOneReturns)
    print("BEGIN waiting\n\(bad)\nEND waiting")
}
