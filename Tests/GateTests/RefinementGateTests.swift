import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// `@Refinement` returns the simpler model itself; the export checks it as TLC's `INSTANCE`.
@Suite struct RefinementGateTests {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

    @Test func aRefinementBecomesTheCommittedModules() throws {
        let source = try String(contentsOf: Self.folder.appendingPathComponent("Models/Tally.swift"), encoding: .utf8)
        let result = Gate.check(source: source, file: "Tally.swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(result.models.map(\.name.swift) == ["Tally", "Digits", "DigitsSkipping", "DigitsUnfair"])
        for model in result.models {
            let committed = Self.folder.appendingPathComponent("Exported/\(model.name.swift).tla")
            #expect(try model.exported().tla == String(contentsOf: committed, encoding: .utf8))
        }
        let digits = try #require(result.models.first { $0.name.swift == "Digits" })
        #expect(digits.dump.contains("refinement asTally = Tally(limit: 8, count: "), "\(digits.dump)")
        #expect(try digits.exported().configuration.contains("PROPERTY asTally"))
    }

    @Test func aRefinementMayBeWrittenBeforeItsTarget() throws {
        let source = """
            @TLAModel struct Fine {
                private(set) var n = 0
                @Action @Fair mutating func up() throws { try #when(n < 2); n += 1 }
                @Refinement var coarse: Coarse { Coarse(m: n) }
            }
            @TLAModel struct Coarse {
                private(set) var m = 0
                @Action @Fair mutating func up() throws { try #when(m < 2); m += 1 }
            }

            """
        let result = Gate.check(source: source, file: "M.swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(result.models.map(\.name.swift) == ["Fine", "Coarse"])
    }

    @Test func aSafetyMappingKeepsTheInitializerOrderAndUsesOnlyStartAndSteps() throws {
        let source = """
            @TLAModel struct Target {
                private(set) var value = 0
                let limit: Int
                @Action @Fair mutating func tick() throws { try #when(value < limit); value += 1 }
            }
            @TLAModel struct Fine {
                let bound: Int
                private(set) var count = 0
                @Action mutating func add() throws { try #when(count <= bound); count += 1 }
                @Refinement(behavior: .initialAndNext) var simple: Target { Target(value: count, limit: bound + 1) }
            }
            """
        let result = Gate.check(source: source, file: "M.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.last)
        let tla = try model.exported().tla
        #expect(tla.contains("INSTANCE Target WITH limit <- bound + 1, value <- count"))
        #expect(tla.contains("simple_target!Init /\\ [][simple_target!Next]_simple_state"))
        #expect(!tla.contains("simple_target!Spec"))
    }

    @Test(arguments: [
        ("@Refinement var r: Coarse { Coarse(m: n) }",
            "`Coarse` is not a `@TLAModel` of this module that the gate accepted, so nothing can refine it.", "Coarse"),
        ("@Refinement var r: Target { Target(m: n) }",
            "Give every setting and state property of `Target`, by name, in the order declared: `Target(limit:m:)`.", "Target(m: n)"),
        ("@Refinement var r: Target { Target(limit: true, m: n) }", "`limit` is int, not bool.", "true"),
        ("@Refinement var r: Target { let t = Target(limit: 1, m: n); return t }",
            "A refinement is `@Refinement var name: Model { Model(setting: value, field: value) }`.", "@Refinement var r: Target { let t = Target(limit: 1, m: n); return t }"),
    ] as [(String, String, String)])
    func aRefinementOutsideTheSubsetIsRefused(member: String, message: String, place: String) throws {
        let source = """
            @TLAModel struct Target {
                let limit: Int
                private(set) var m = 0
                @Action mutating func up() throws { try #when(m < limit); m += 1 }
            }
            @TLAModel struct M {
                private(set) var n = 0
                \(member)
            }

            """
        let result = Gate.check(source: source, file: "M.swift")
        let diagnostic = try #require(result.diagnostics.first, "nothing was refused")
        #expect(diagnostic.message == message)
        let bytes = Array(source.utf8)[diagnostic.span.utf8]
        #expect(String(decoding: bytes, as: UTF8.self) == place)
    }
}
