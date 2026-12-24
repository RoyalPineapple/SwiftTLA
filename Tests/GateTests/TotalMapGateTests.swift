import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct TotalMapGateTests {
    private func models(_ source: String) throws -> [Model] {
        let result = Gate.check(source: source, file: "Maps.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return result.models
    }

    @Test(arguments: ["FormalDictionary<Int, Bool>", "SwiftTLA.FormalDictionary<Int, Bool>"])
    func aFormalDictionaryKeepsPartialLookup(_ type: String) throws {
        let held = try models("""
            @TLAModel struct Flags {
                private(set) var flags: \(type) = [1: true]
                @Invariant var present: Bool { flags[2] == nil }
            }
            """)
        let model = try #require(held.first)
        #expect(model.fields.first?.type == .dictionary(.int, .bool))
        #expect(try model.exported().tla.contains("present == 2 \\notin DOMAIN flags"))
    }

    @Test(arguments: [
        ("", "FormalDictionary<Int>"), ("", "SwiftTLA.FormalDictionary<Int, Bool, String>"),
        ("", "Other.FormalDictionary<Int, Bool>"), ("typealias FormalDictionary = Int", "FormalDictionary<Int, Bool>"),
        ("struct SwiftTLA { let value: Int }", "SwiftTLA.FormalDictionary<Int, Bool>")
    ])
    func malformedAndShadowedDictionaryAliasesAreRefused(_ declaration: String, _ type: String) {
        let result = Gate.check(source: """
            @TLAModel struct Flags {
                \(declaration)
                private(set) var flags: \(type) = [1: true]
            }
            """, file: "Flags.swift")
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
    }

    @Test func nestedGridUsesTheExistingSwiftModel() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("SwiftTLATests/Frontend/TotalMapFixtures.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let model = try #require(try models(source).first)
        let tla = try model.exported().tla
        #expect(tla.contains("[marks EXCEPT ![row]"))
        #expect(tla.contains("[marks[row] EXCEPT ![column]"))
        #expect(tla.contains("[filled EXCEPT ![row]"))
        #expect(tla.contains("column \\in DOMAIN marks[row]"))
    }

    @Test func mappingDictionaryValuesCanChangeTheirTypeAndStillInsertKeys() throws {
        let source = """
            @TLAModel struct Converted {
                private(set) var counts: [Int: Int] = [1: 2]
                private(set) var flags: [Int: Bool] = [:]
                @Action mutating func convert() {
                    flags = counts.mapValues { count in count > 0 }
                    flags[3] = true
                }
            }
            """
        let model = try #require(try models(source).first)
        let tla = try model.exported().tla
        #expect(tla.contains("3 :> TRUE @@"))
        #expect(tla.contains("IN count > 0"))
        #expect(!tla.contains("EXCEPT ![3]"))
    }

    @Test func onlyADictionaryCanGrowInARecord() throws {
        let source = """
            @TLAModel struct Mixed {
                struct Box {
                    var fixed: TotalMap<Int, Int>
                    var growing: [Int: Int]
                }
                private(set) var box = Box(fixed: TotalMap(keys: [1], repeating: 0), growing: [1: 0])
                @Action mutating func update() {
                    box.fixed[1] = 2
                    box.growing[2] = 3
                }
            }
            """
        let model = try #require(try models(source).first)
        let tla = try model.exported().tla
        #expect(tla.contains("[box.fixed EXCEPT ![1] = 2]"))
        #expect(tla.contains("2 :> 3 @@"))
        #expect(tla.contains("update_defined == 1 \\in DOMAIN box.fixed"))
    }

    @Test func explicitTypesAndOptionalValuesKeepTheirMeaning() throws {
        let source = """
            @TLAModel struct Marks {
                private(set) var marks = TotalMap<Int, Int?>(keys: [1, 1, 2], repeating: nil)
                @Action mutating func clear() { marks[1] = nil }
            }
            """
        let model = try #require(try models(source).first)
        #expect(model.fields.first?.type == .totalMap(.int, .optional(.int)))
        #expect(try model.exported().tla.contains("[marks EXCEPT ![1] = None]"))
    }

    @Test func repeatingEvaluatesEvenWithNoKeys() throws {
        let source = """
            @TLAModel struct Empty {
                private(set) var marks = TotalMap<Int, Int>(keys: [], repeating: 0)
                @Action mutating func reset(@In(0...1) divisor: Int) {
                    marks = TotalMap(keys: [], repeating: 1 / divisor)
                }
            }
            """
        let model = try #require(try models(source).first)
        let tla = try model.exported().tla
        #expect(tla.contains("reset_defined =="))
        #expect(tla.contains("divisor /= 0"))
    }

    @Test func omittingTheKeysRequiresAFiniteEnum() throws {
        let source = """
            @TLAModel struct M {
                private(set) var values: TotalMap<Int, Bool> = TotalMap(repeating: false)
            }
            """
        let result = Gate.check(source: source, file: "M.swift")
        let error = try #require(result.diagnostics.first)
        #expect(error.message.contains("an enum without payloads"))
        #expect(String(decoding: Array(source.utf8)[error.span.utf8], as: UTF8.self) == "TotalMap(repeating: false)")
    }
}
