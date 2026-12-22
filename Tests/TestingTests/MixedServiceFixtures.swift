import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct MixedService {
    private(set) var available = false

    @Action mutating func refresh() { available = true }

    @Action mutating func reserve() -> Bool {
        let accepted = available
        available = false
        return accepted
    }

    @Reachable var refreshed: Bool { available }
}

@TLAModel
struct MixedServiceOwner {
    @Linked var service = MixedService()

    @Action mutating func refresh() throws {
        try $service.send(.refresh)
    }
}
