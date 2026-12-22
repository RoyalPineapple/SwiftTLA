import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct EnabledActionPayloadGateTests {
    @Test func theGeneratedPayloadLabelIsRequiredEvenWhenTheMethodArgumentIsUnlabeled() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("SwiftTLATests/Frontend/EnabledActionPayloadFixtures.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let result = Gate.check(source: source, file: file.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "EnabledActionPayload" })
        let module = try model.exported()
        #expect(module.configuration.contains("INVARIANT MoveAvailability"))
        #expect(module.tla.contains("ENABLED Move(1)"))
        #expect(module.tla.contains("ENABLED Move(2)"))
        #expect(module.tla.contains("THEN ENABLED Move(3) ELSE FALSE"))

        let unlabeled = source.replacingOccurrences(of: ".move(step: 1)", with: ".move(1)")
        try #require(unlabeled != source)
        let rejected = Gate.check(source: unlabeled, file: file.path)
        #expect(!rejected.models.contains { $0.name.swift == "EnabledActionPayload" })
        #expect(rejected.diagnostics.contains { $0.message.contains("generated Action case") && $0.message.contains("label") },
            "\(rejected.diagnostics)")
    }
}
