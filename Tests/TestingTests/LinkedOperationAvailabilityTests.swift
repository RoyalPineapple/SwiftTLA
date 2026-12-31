@testable import CheckFixtures
@testable import SwiftTLA
import Testing

struct LinkedOperationAvailabilityTests {
    @Test func compositeExposesOnlyItsPublicDoorActions() throws {
        let link = try #require(ThreeLevels._SwiftTLASystem._links.first { $0.role == "relay" })
        #expect(link.operations == ["begin"])
        #expect(_CheckedSubject<CountRelay>._inputNames == ["begin": "begin"])
        #expect(SystemLink._operations(_CheckedSubject<CountRelay>.self, direct: ["counted"], forwarding: []) == nil)
    }

    @Test func unusedServiceHasAKnownEmptyInputScope() throws {
        let links = UnusedLinkedWitnessStore._SwiftTLASystem._links
        let used = try #require(links.first { $0.role == "inventory" })
        let unused = try #require(links.first { $0.role == "spare" })
        #expect(used.operations == ["reserve"])
        let operations = try #require(unused.operations)
        #expect(operations.isEmpty)
    }

    @Test func procedureCallContributesToItsForwardedRequirementScope() throws {
        let links = LinkedProcedureWitnessStore._SwiftTLASystem._links
        try #require(links.count == 1)
        let inventory = try #require(links.first)
        #expect(inventory.role == "inventory")
        #expect(inventory.operations == ["reserve"])
    }

    @Test func unresolvedAddressedDoorDoesNotClaimAKnownEmptyScope() throws {
        let stock = try #require(AddressedStock._SwiftTLASystem._links.first { $0.role == "stock" })
        let lamps = try #require(LinkedCopiesRoom._SwiftTLASystem._links.first { $0.role == "lamps" })
        #expect(stock.operations == nil)
        #expect(lamps.operations == nil)
    }

    @Test func unknownDirectOrForwardedMetadataInvalidatesTheCompleteInputScope() {
        let service = AliasInventory.self
        #expect(SystemLink._operations(service, direct: ["reserve"], forwarding: []) == ["Reserve"])
        #expect(SystemLink._operations(service, direct: ["reserve", "unresolved"], forwarding: []) == nil)
        #expect(SystemLink._operations(service, direct: ["reserve"], forwarding: [["Reserve"], nil]) == nil)
        #expect(SystemLink._operations(service, direct: ["reserve"], forwarding: [nil, ["Reserve"]]) == nil)
        #expect(SystemLink._operations(service, direct: [], forwarding: [[]]) == [])
    }
}
