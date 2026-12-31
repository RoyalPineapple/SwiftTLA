@testable import CheckFixtures
@testable import SwiftTLA
import SwiftTLATesting
import Testing

struct MixedServiceTests {
    @Test("One-way refresh reaches the service claim through the checked owner")
    func reachesService() async throws {
        let report = try await #check(MixedServiceOwner.self)
        #expect(report.claims["service.refreshed"] == .reached)
    }

    @Test("A one-way send to a service with result actions uses only its physical inbox")
    func oneWay() throws {
        let routes = MixedServiceOwner._SwiftTLASystem._links
        let route = try #require(routes.first)
        #expect(routes.count == 1)
        #expect(route.role == "service")
        #expect(route.receives)
        #expect(!route.returns)
        #expect(MixedService._hasReplies)
        #expect(MixedServiceOwner._SwiftTLASystem.wires.count == 1)
        #expect(_CheckedSubject<MixedServiceOwner>.capacities == [1])
        try _CheckedSubject<MixedServiceOwner>.validateRoutes(routes)

        var phantomReturn = route
        phantomReturn.returns = true
        #expect(throws: LinkedPlanError.self) {
            try _CheckedSubject<MixedServiceOwner>.validateRoutes([phantomReturn])
        }
    }
}
