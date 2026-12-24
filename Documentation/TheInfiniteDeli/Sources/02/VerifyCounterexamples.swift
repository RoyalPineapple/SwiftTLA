import DeliMenu
import SwiftTLA
import SwiftTLATesting
import Testing

@Test func numberCheck() async throws {
    var failure: SwiftTLATesting.CheckReport?
    await withKnownIssue {
        failure = try await #check(PileDeli.self, configuration: .init(menu: [.blt, .grilledCheese]))
    }
    let bad = try #require(failure)
    #expect(bad.claims.values.contains(.violated))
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
