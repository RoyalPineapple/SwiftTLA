import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    /// The sender offers 2...5 and the receiver offers 2...4. A posted 5 is a
    /// valid call even with a runnable child. The receiver's own guard rejects 3.
    @Test func externalDomainsAndPostedArguments() throws {
        let file = CompositionShapeTLCTests.shapes.deletingLastPathComponent().appendingPathComponent("PendingSettlement.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let receiver = try #require(result.models.first { $0.name.swift == "PendingSettlement" })
        let direct = try graph(receiver, count: 24)
        #expect(direct.contains { $0.contains(" -record-> ") && $0.contains("observed=4") })
        #expect(!direct.contains { $0.contains("observed=3") || $0.contains("observed=5") })

        let desk = try #require(result.models.first { $0.name.swift == "SettlementDesk" })
        let posted = try graph(desk, count: 253, comparison: true)
        let rows = Set(posted.map(CompositionShapeTLCTests.sortingRecordFields))
        #expect(rows.count == 631)
        func queued(_ item: Int) -> String {
            "posted=\(item),receiver=[grants|->1,observed|->0,search|->[pending|->TRUE,position|->\"finish\"],stock|->1],"
                + "receiver_inbox=<<[record|->[item|->\(item)]]>>"
        }
        let accepted = queued(5)
        let delivered = "posted=5,receiver=[grants|->1,observed|->5,search|->[pending|->TRUE,position|->\"finish\"],stock|->1],"
            + "receiver_inbox=<<>>"
        #expect(rows.contains("\(accepted) -receiver_receive-> \(delivered)"))
        #expect(rows.contains { $0.hasPrefix("\(accepted) -receiver_search_finish-> ") })
        let refused = queued(3)
        #expect(rows.contains { $0.hasSuffix(" -submit-> \(refused)") })
        #expect(!rows.contains { $0.hasPrefix("\(refused) -receiver_receive-> ") })

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, log, _) = try runTLC(desk, in: directory)
        #expect(status != 0 && log.contains("Invariant NoUnacceptedMessage is violated"), "\(log)")
    }
}
