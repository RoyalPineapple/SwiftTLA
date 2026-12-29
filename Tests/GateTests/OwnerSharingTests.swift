import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    @Test("Only a selected branch must have a defined output argument", arguments: [false, true])
    func ownerSharingNested(invalid: Bool) throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/OwnerSharingFixtures.swift")
        let clean = try String(contentsOf: url, encoding: .utf8)
        let source = invalid ? clean.replacingOccurrences(of: "if code == 3", with: "if code == 2") : clean
        let result = Gate.check(source: source, file: url.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "ReceiptBook" })
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, log, _) = try runTLC(model, in: directory)
        if invalid {
            #expect(status == 12, "\(log)")
            #expect(log.contains("Invariant collect_defined is violated"), "\(log)")
        } else {
            #expect(status == 0, "\(log)")
            #expect(log.contains("2 distinct states found, 0 states left on queue."), "\(log)")
        }
    }

    @Test("Fresh TLC agrees on every ticket, receiving instance, duplicate and label")
    func ownerSharingReceipts() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/OwnerSharingFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: url, encoding: .utf8), file: url.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "SharedTicketDesk" })
        let actual = try graph(model, count: 4)
        #expect(try actual == composed("SharedTicketDesk", actual))
    }
}
