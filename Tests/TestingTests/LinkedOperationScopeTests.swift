@testable import CheckFixtures
@testable import SwiftTLA
import Testing

struct LinkedOperationScopeTests {
    private static func expectOperations(_ links: [SystemLink], _ expected: [String: Set<String>]) {
        #expect(links.count == expected.count)
        #expect(Set(links.map(\.role)) == Set(expected.keys))
        for link in links {
            #expect(link.operations == expected[link.role], "\(link.role)")
        }
    }

    @Test func inventoryRequestsAreCollectedAtTheirPhysicalService() {
        Self.expectOperations(Store._SwiftTLASystem._links, ["inventory": ["reserve", "remove"]])
        Self.expectOperations(MixedStore._SwiftTLASystem._links, ["inventory": ["reserve", "remove"]])
        Self.expectOperations(IndependentInventoryStore._SwiftTLASystem._links, [
            "checkoutInventory": ["reserve"], "warehouseInventory": ["reserve"]
        ])
    }

    @Test func aliasesRetainTheFormalOperationAcrossForwarding() {
        Self.expectOperations(DirectAliasOwner._SwiftTLASystem._links, ["inventory": ["Reserve"]])
        Self.expectOperations(ForwardedAliasOwner._SwiftTLASystem._links, ["inventory": ["Reserve"]])
    }

    @Test func unusedReturningOperationsDoNotExpandAOneWayScope() {
        Self.expectOperations(MixedServiceOwner._SwiftTLASystem._links, ["service": ["refresh"]])
        Self.expectOperations(InjectedOneWayOwner._SwiftTLASystem._links, ["service": ["refresh"]])
    }

    @Test func handlerSendsAndSeparateRolesHaveExactOperationScopes() {
        Self.expectOperations(SharedStock._SwiftTLASystem._links, ["inventory": ["reserve", "remove"]])
        Self.expectOperations(SeparateStock._SwiftTLASystem._links, ["first": ["reserve"], "second": ["remove"]])
    }
}
