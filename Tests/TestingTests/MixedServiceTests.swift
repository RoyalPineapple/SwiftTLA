@testable import SwiftTLA
import SwiftTLATesting
import Testing

struct MixedServiceTests {
    @Test("A one-way send to a service with result actions uses only its physical inbox")
    func oneWay() async throws {
        let routes = MixedServiceOwner._SwiftTLASystem._links
        let route = try #require(routes.first)
        #expect(routes.count == 1)
        #expect(route.role == "service")
        #expect(route.receives)
        #expect(!route.returns)
        #expect(MixedService.Machine._hasReplies)
        #expect(MixedServiceOwner._SwiftTLASystem.wires.count == 1)
        #expect(MixedServiceOwner.Machine.capacities == [1])
        try MixedServiceOwner.Machine.validateRoutes(routes)

        var phantomReturn = route
        phantomReturn.returns = true
        #expect(throws: LinkedPlanError.self) {
            try MixedServiceOwner.Machine.validateRoutes([phantomReturn])
        }
        let report = try await mixedServiceReport()
        #expect(report.claims["service.refreshed"] == .reached)
    }
}

private func mixedServiceReport() async throws -> SwiftTLATesting.CheckReport {
    try await #check(MixedServiceOwner.self)
}
