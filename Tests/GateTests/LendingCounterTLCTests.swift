import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    @Test func recallReservesOnlySendsReachableFromTheDelivery() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/LendingFixtures.swift")
        let original = try String(contentsOf: file, encoding: .utf8)
        for sends in [false, true] {
            let input = sends ? original.replacingOccurrences(of: "outputs.dropOff()", with: "outputs.request()",
                options: [], range: original.range(of: "outputs.dropOff()")) : original
            let result = Gate.check(source: input, file: file.path)
            let model = try #require(result.models.first { $0.name.swift == "LendingCounter" }, "\(result.diagnostics)")
            let key = try #require(result.memberRecords.first { $0.name == "LendingCounter" }).key
            let costs = try #require(result.effects[key]).operations
            #expect(costs["ask"]?.links["desk"] == 1)
            #expect(costs["$desk.outputs"]?.links["desk"] == (sends ? 1 : 0))
            let tla = try model.exported().tla
            let delivery = try #require(tla.components(separatedBy: "deskSaid ==\n").dropFirst().first)
                .components(separatedBy: "\n\n")[0]
            #expect(delivery.contains("Len(desk_inbox) + 1 <= 2") == sends)
        }
    }

    /// The same claim as CheckingMachinesTogetherTests.deliveryIsFair, on the exported model.
    @Test func recallArrivesWithFairDelivery() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/LendingFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        let model = try #require(result.models.first { $0.name.swift == "LendingCounter" }, "\(result.diagnostics)")
        let configuration = try model.exported().configuration
        try #require(configuration.contains("PROPERTY recallArrives"))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, log, _) = try runTLC(model, in: directory)
        #expect(status == 0, "\(log)")
    }
}
