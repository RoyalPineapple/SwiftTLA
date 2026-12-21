import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct LinkedProcedureCheckout {
    @Linked var inventory: Inventory
    private(set) var reserved = false
    private(set) var answered = false

    @Process private mutating func buy() async throws {
        reserved = try await request()
        answered = true
    }

    private mutating func request() async throws -> Bool {
        return try await inventory.reserve()
    }
}
