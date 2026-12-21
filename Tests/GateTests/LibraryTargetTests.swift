import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct LibraryTargetTests {
    @Test func aDirectLibraryDependencySuppliesItsAuthoredMethods() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Demo/ApplePlatformDemo/Sources")
        func source(_ name: String) throws -> (file: String, source: String) {
            let path = root.appendingPathComponent(name)
            return (path.path, try String(contentsOf: path, encoding: .utf8))
        }
        let pair = try source("AccessoryReset/AccessoryResetPair.swift")
        let policy = try source("AccessoryPolicy/ResetPolicy.swift")
        let result = Gate.check(sources: [pair], libraries: ["AccessoryPolicy": [policy]])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        #expect(model.name.swift == "AccessoryResetPair")
        let exported = try model.exported()
        #expect(exported.tla.contains("ResetPolicy_accepts"))
        #expect(exported.tla.contains("connect ==\n    /\\ ~accessory.connected\n    /\\ hub.powered"))
        #expect(exported.configuration.contains("INVARIANT installedNoticeKeepsAccessorySafe"))
        let missing = Gate.check(sources: [pair])
        #expect(missing.diagnostics.first?.message.contains("AccessoryPolicy") == true)
        let other = ("Other.swift", "extension Int { func always() -> Bool { true } }")
        let untrusted = Gate.check(sources: [pair], libraries: ["AccessoryPolicy": [policy, other]])
        #expect(untrusted.diagnostics.first?.message.contains("AccessoryPolicy") == true)
    }
}
