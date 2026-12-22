import DeliMenu
import SwiftTLATesting
import Testing

@Test func oversell() async throws {
    let report = try await #check(UnreservedTill.self, configuration: .init(buzzerCount: 5, menu: Set(MenuItem.allCases), portions: 5),
                                  claims: \.enoughReubens, failing: \.enoughReubens)
    print("BEGIN before\n\(report)\nEND before")
    _ = try await report.replay(on: UnreservedTill.Machine.Actor.self, configuration: .init(buzzerCount: 5, menu: Set(MenuItem.allCases), portions: 5))
}

@Test func wrongLunch() async throws {
    let report = try await #check(HotDogTill.self, configuration: .init(buzzerCount: 5, menu: Set(MenuItem.allCases), portions: 5),
                                  claims: \.rightSandwich, failing: \.rightSandwich)
    print("BEGIN hotDog\n\(report)\nEND hotDog")
    _ = try await report.replay(on: HotDogTill.Machine.Actor.self, configuration: .init(buzzerCount: 5, menu: Set(MenuItem.allCases), portions: 5))
}

@Test func noSales() async throws {
    let report = try await #check(RefusingTill.self, configuration: .init(buzzerCount: 5, menu: Set(MenuItem.allCases), portions: 5),
                                  failing: \.soldEverything)
    #expect(report.claims.values.contains(.notReached))
    print("BEGIN refused\n\(report)\nEND refused")
}
