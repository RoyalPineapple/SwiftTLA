import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// A plain enum, with no raw type and no payloads, means the same with or without `CaseIterable`: its cases are model
/// values, it keys a `TotalMap`, and an action argument of its type takes every case.
struct PlainEnumGateTests {
    private func exported(_ conformances: String) throws -> String {
        let source = """
            @TLAModel struct Lamp {
                enum Color\(conformances) { case red, green, blue }
                private(set) var color: Color = .red
                private(set) var seen: TotalMap<Color, Bool> = TotalMap(repeating: false)
                @Action mutating func paint(next: Color) throws {
                    try #when(next != color)
                    color = next
                    seen[next] = true
                }
                @Invariant var neverAllSeen: Bool { !(seen[.red] && seen[.green] && seen[.blue]) }
            }
            """
        let result = Gate.check(source: source, file: "Lamp.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first).exported().tla
    }

    @Test func aPlainEnumExportsAsItDoesWhenItSaysCaseIterable() throws {
        let plain = try exported("")
        #expect(plain == (try exported(": CaseIterable")))
        #expect(plain == (try exported(": Hashable, Sendable, CaseIterable")))
        #expect(plain.contains("{red, green, blue}"))
    }

    /// An enum with a `String` raw type stays an enum: it keys a `TotalMap` and is not a `String`, and its cases export
    /// as their raw spellings.
    @Test func aStringEnumKeysAMapAndIsNoString() throws {
        func check(_ helper: String) -> Gate.Result {
            Gate.check(source: """
                @TLAModel struct Jugs {
                    enum Jug: String, CaseIterable { case small = "j1", big = "j2" }
                    private(set) var filled: TotalMap<Jug, Int> = TotalMap(repeating: 0)
                    @Action mutating func fill() { filled = Self.full(filled) }
                    \(helper)
                }
                """, file: "Jugs.swift")
        }
        let typed = check("private static func full(_ jugs: TotalMap<Jug, Int>) -> TotalMap<Jug, Int> { TotalMap(repeating: 1) }")
        #expect(typed.diagnostics.isEmpty, "\(typed.diagnostics)")
        #expect(try #require(typed.models.first).exported().tla.contains("\"j1\""))
        let strings = check("private static func full(_ jugs: TotalMap<String, Int>) -> TotalMap<Jug, Int> { TotalMap(repeating: 1) }")
        #expect(strings.diagnostics.map(\.message) == ["`full` takes TotalMap(string, int) here, not TotalMap(enum(Jug), int)."])
    }
}
