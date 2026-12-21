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

extension LibraryTargetTests {
    @Test func aSharedEnumSuppliesValuesAndCannotSupplyMethods() throws {
        let input = """
            import Palette
            @TLAModel struct Light {
                private(set) var color: Color = .red
                @Action mutating func go() { color = .green }
            }
            """
        let colors = #"@TLAShared enum Color: String, CaseIterable { case red = "R", green = "G" }"#
        func read(_ library: String) -> Gate.Result {
            Gate.check(sources: [("Light.swift", input)], libraries: ["Palette": [("Color.swift", library)]])
        }
        let result = read(colors)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let tla = try model.exported().tla
        #expect(tla.contains(#""R""#))
        #expect(tla.contains(#""G""#))

        for extra in [
            "@TLAShared enum Other { case blue; static func change() -> Int { 42 } }",
            "enum Other { case blue }",
            "extension Int { func always() -> Bool { true } }"
        ] {
            let refused = read(colors + "\n" + extra)
            #expect(refused.models.isEmpty)
            #expect(refused.diagnostics.contains { $0.message.contains("Palette") })
        }
    }
}
