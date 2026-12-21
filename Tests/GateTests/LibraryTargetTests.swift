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

extension LibraryTargetTests {
    @Test func aSharedRecordResolvesItsFieldsInItsOwnModule() throws {
        let input = """
            import Palette
            @TLAModel struct Light {
                enum Color: String { case red = "local" }
                private(set) var pair: Pair = Pair(first: .red, second: .green)
                @Action mutating func swap() { pair = Pair(first: pair.second, second: pair.first) }
            }
            """
        let pair = "@TLAShared struct Pair { let first: Color; let second: Color }"
        let colors = #"@TLAShared enum Color: String { case red = "R", green = "G" }"#
        func read(_ library: String) -> Gate.Result {
            Gate.check(sources: [("Light.swift", input)], libraries: ["Palette": [("Pair.swift", pair), ("Color.swift", library)]])
        }
        let result = read(colors)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let tla = try model.exported().tla
        #expect(tla.contains(#"pair = [first |-> "R", second |-> "G"]"#))
        #expect(tla.contains("pair' = [first |-> pair.second, second |-> pair.first]"))
        #expect(read("").models.isEmpty)
        for extra in [
            "struct Other { let value: Int }",
            "@TLAShared struct Other { let value: Int; func change() -> Int { 42 } }",
            "@TLAShared struct Other { @Wrapped var value: Int }",
            "@TLAShared struct Other { let value: Missing }",
            "@TLAShared struct Other { let next: [Other] }",
            "@TLAShared struct Int { let value: Bool }"
        ] {
            let refused = read(colors + "\n" + extra)
            #expect(refused.models.isEmpty)
            #expect(refused.diagnostics.contains { $0.message.contains("Palette") })
        }
    }

    @Test func anUnqualifiedSharedTypeMustComeFromOnlyOneModule() {
        let input = """
            import A
            import B
            @TLAModel struct Holder {
                private(set) var value: Entry = Entry(number: 0)
                @Action mutating func clear() { value = Entry(number: 0) }
            }
            """
        let entry = "@TLAShared struct Entry { let number: Int }"
        let result = Gate.check(sources: [("Holder.swift", input)], libraries: [
            "A": [("A.swift", entry)], "B": [("B.swift", entry)]
        ])
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message.contains("Entry") })
    }
}
