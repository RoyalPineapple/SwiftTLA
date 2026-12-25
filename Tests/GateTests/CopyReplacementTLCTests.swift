import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    private func copyReplacement(_ name: String, copies: [String: Int] = [:]) throws -> Model {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/CopyReplacementFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path, copies: copies)
        return try #require(result.models.first { $0.name.swift == name }, "\(result.diagnostics)")
    }

    /// `CopyReplacementTests` expects the native checker to reach the same goals.
    @Test(arguments: ["TicketHall", "NestedTicketStore"])
    func reopenedCopyStartsFreshInTheExport(_ name: String) throws {
        let model = try copyReplacement(name, copies: ["clients": 1])
        for goal in ["freshAfterEarlyReopen", "freshAfterLateReopen"] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            // The nested hall's actions are large expressions: TLC needs more than the default heap to read them.
            let (_, log, _) = try runTLC(model, in: directory, reaching: goal, heap: name == "NestedTicketStore" ? "1g" : "512m")
            #expect(log.contains("Invariant \(goal)_unreached is violated"), "\(goal): \(log)")
        }
    }

    /// The export keeps the projection on `tick` next to the owned process, as the native checker does.
    @Test func projectedFairnessNextToAProcessInTheExport() throws {
        let model = try copyReplacement("ProjectedTicker")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, log, _) = try runTLC(model, in: directory)
        let tla = try model.exported().tla
        #expect(status == 0, "\(tla)\n\(log)")
    }
}
