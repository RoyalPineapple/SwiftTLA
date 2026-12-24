import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    /// `PerIdSystemTests` expects the native checker to give the same verdicts and the same 28 states.
    @Test(arguments: [("BuzzerTill", nil), ("ForgetfulTill", "everyBuzzerComesBack")] as [(String, String?)])
    func aClaimPerIdOverALinkedMember(name: String, violated: String?) throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/PerIdSystemFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        let model = try #require(result.models.first { $0.name.swift == name }, "\(result.diagnostics)")
        #expect(try model.exported().tla.contains("everyBuzzerComesBack == \\A buzzer \\in 1..2 : []<>("))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, log, _) = try runTLC(model, in: directory)
        #expect(log.contains(" 28 distinct states found"), "\(log)")
        if let violated {
            #expect(log.contains("Temporal property \(violated) was violated."), "\(log)")
        } else {
            #expect(status == 0, "\(log)")
        }
    }
}
