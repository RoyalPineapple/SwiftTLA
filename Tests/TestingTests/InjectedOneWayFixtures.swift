import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct InjectedOneWayClient {
    @Linked var endpoint: MixedService
    private(set) var requested = false

    @Action mutating func refresh() throws {
        try #when(!requested)
        requested = true
        try $endpoint.send(.refresh)
    }
}

@TLAModel
struct InjectedOneWayForwarder {
    @Linked var supplied: MixedService
    @Owned private(set) var client = InjectedOneWayClient(endpoint: \Self.$supplied)

    @Action mutating func refresh() throws {
        try client.refresh()
    }
}

@TLAModel
struct InjectedOneWayOwner {
    @Linked(capacity: 2) var service = MixedService()
    @Owned private(set) var direct = InjectedOneWayClient(endpoint: \Self.$service)
    @Owned private(set) var forwarded = InjectedOneWayForwarder(supplied: \Self.$service)

    @Action mutating func refreshDirect() throws {
        try direct.refresh()
    }

    @Action mutating func refreshForwarded() throws {
        try forwarded.refresh()
    }

    @Reachable var bothRequested: Bool { direct.requested && forwarded.client.requested }
}
