import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct DirectedCallExportTests {
    static let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("CheckFixtures/DirectedCallsFixtures.swift")

    @Test func oneOwner() throws {
        let input = try String(contentsOf: Self.source, encoding: .utf8)
        let result = Gate.check(source: input, file: Self.source.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "Store" })
        let tla = try model.exported().tla
        #expect(tla.contains("VARIABLES inventory, checkout, warehouse, inventory_inbox, inventory_outbox"))
        #expect(tla.contains("checkout"))
        #expect(tla.contains("warehouse"))
        #expect(tla.contains("reserve"))
        #expect(tla.contains("remove"))
        #expect(!tla.contains("checkout_inventory_inbox"))
        #expect(!tla.contains("warehouse_inventory_inbox"))
        #expect(!result.models.contains { $0.name.swift == "Checkout" })
        let independent = try #require(result.models.first { $0.name.swift == "IndependentInventoryStore" })
        let independentTLA = try independent.exported().tla
        #expect(independentTLA.contains("checkoutInventory_inbox"))
        #expect(independentTLA.contains("warehouseInventory_inbox"))
    }

    @Test(arguments: ["Checkout()", "Checkout(inventory: \\Self.$warehouse)", "Checkout(inventory: \\Other.$inventory)"])
    func invalidWiring(_ replacement: String) throws {
        let input = try String(contentsOf: Self.source, encoding: .utf8)
            .replacingOccurrences(of: "Checkout(inventory: \\Self.$inventory)", with: replacement)
        let result = Gate.check(source: input, file: Self.source.path)
        #expect(!result.diagnostics.isEmpty)
        #expect(!result.models.contains { $0.name.swift == "Store" })
    }
}

extension DirectedCallExportTests {
    @Test(arguments: [
        "reserved = try inventory.reserve()",
        "try $inventory.send(.reserve)",
        "reserved = try await inventory.remove(unknown: true)"
    ])
    func invalidValueCall(_ statement: String) throws {
        let input = try String(contentsOf: Self.source, encoding: .utf8)
            .replacingOccurrences(of: "reserved = try await inventory.reserve()", with: statement)
        let result = Gate.check(source: input, file: Self.source.path)
        #expect(!result.diagnostics.isEmpty)
        #expect(!result.models.contains { $0.name.swift == "Store" })
    }

    @Test func discardedReplyPointsToAuthoredAssignment() throws {
        func source(_ destination: String) -> String {
            """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel struct Vault {
                private(set) var closed = false
                @Action mutating func arm() -> Bool {
                    closed = true
                    return true
                }
            }

            @TLAModel struct Panel {
                @Linked var vault = Vault()
                private(set) var armed = false
                @Process private mutating func start() async throws {
                    \(destination) = try await vault.arm()
                }
            }
            """
        }

        let accepted = Gate.check(source: source("armed"), file: "Panel.swift")
        try #require(accepted.diagnostics.isEmpty, "\(accepted.diagnostics)")
        #expect(accepted.models.contains { $0.name.swift == "Panel" })

        let input = source("_")
        let rejected = Gate.check(source: input, file: "Panel.swift")
        let issue = try #require(rejected.diagnostics.first)
        #expect(issue.message.contains("discarding"))
        #expect(String(decoding: Array(input.utf8)[issue.span.utf8], as: UTF8.self) == "_")
        #expect(!rejected.models.contains { $0.name.swift == "Panel" })
    }

    @Test func capacityOnRequirement() throws {
        let input = try String(contentsOf: Self.source, encoding: .utf8)
            .replacingOccurrences(of: "@Linked var inventory: Inventory", with: "@Linked(capacity: 2) var inventory: Inventory")
        let result = Gate.check(source: input, file: Self.source.path)
        #expect(!result.diagnostics.isEmpty)
        #expect(!result.models.contains { $0.name.swift == "Store" })
    }
}
