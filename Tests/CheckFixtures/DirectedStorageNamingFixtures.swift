import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct StorageCollisionClient {
    @Linked var inventory: Inventory
    private(set) var process_waiting = 91
    private(set) var reserved = false
    private(set) var observed = 0

    @Process private mutating func reserve() async throws {
        let waiting = 7
        reserved = try await inventory.reserve()
        observed = waiting
    }
}

@TLAModel
struct StorageCollisionStore {
    @Linked var inventory = Inventory()
    @Owned private(set) var client = StorageCollisionClient(inventory: \Self.$inventory)

    @Invariant var authoredStoragePreserved: Bool { client.process_waiting == 91 }
    @Invariant var atomicResume: Bool { !client.reserved || client.observed == 7 }
    @Reachable var received: Bool { client.reserved && client.observed == 7 }
}
