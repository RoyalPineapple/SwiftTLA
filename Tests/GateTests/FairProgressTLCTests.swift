import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    /// TLC on the export is the reference for what a fair step of a composed model is: `WF_vars` over every variable.
    /// `FairProgressTests` expects the native checker to give the same verdicts.
    @Test func fairProgressOverEveryVariable() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/FairProgressFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        let verdicts: [(model: String, violated: String?)] = [
            ("FairTallyHolder", nil), ("FairChoiceHolder", "finished"), ("AnnouncementListener", nil)
        ]
        for (name, violated) in verdicts {
            let model = try #require(result.models.first { $0.name.swift == name }, "\(result.diagnostics)")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let (status, log, _) = try runTLC(model, in: directory)
            if let violated {
                #expect(log.contains("Temporal property \(violated) was violated."), "\(name): \(log)")
            } else {
                #expect(status == 0, "\(name): \(log)")
            }
        }
    }
}
