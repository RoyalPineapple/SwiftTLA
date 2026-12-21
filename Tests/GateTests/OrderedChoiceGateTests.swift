import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct OrderedChoiceGateTests {
    @Test func aChoiceRequiresOneOrMoreMatchesAndKeepsTheArrayOrder() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Models/Seats.swift")
        let result = Gate.check(source: try String(contentsOf: path, encoding: .utf8), file: path.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        func exported(_ name: String) throws -> ExportedModule {
            try #require(result.models.first { $0.name.swift == name }).exported()
        }
        let one = try exported("Seats")
        let many = try exported("SeatsAmbiguous")
        let none = try exported("SeatsUnavailable")
        for model in [one, many, none] {
            #expect(model.tla.contains("SwiftMin("))
            #expect(model.tla.contains("} /= {}"))
            #expect(model.configuration.contains("INVARIANT take_defined"))
        }
        #expect(many.tla.contains("each >= 1"))
        #expect(none.tla.contains("each > 3"))
        let sequence = try exported("SmallestSequence")
        #expect(sequence.tla.contains("\\intersect DOMAIN"))
        #expect(sequence.tla.contains("\\subseteq DOMAIN"))
        #expect(!sequence.tla.contains("Cardinality("))
    }

    @Test func stringsAndBooleanSequencesHaveAnOrderEvenWhenSeveralCandidatesMatch() throws {
        let result = Gate.check(source: """
            @TLAModel struct Selection {
                private(set) var words: Set<FormalString> = ["é", "z"]
                private(set) var flags: Set<[Bool]> = [[true], [false, true], [false]]
                private(set) var first: FormalString = ""
                private(set) var bits: [Bool] = []
                @Action mutating func take() {
                    first = #choose(from: words) { _ in true }
                    bits = #choose(from: flags) { _ in true }
                }
            }
            """, file: "Selection.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first).exported()
        #expect(!model.tla.contains("Cardinality("))
        #expect(model.tla.contains("SwiftUTF8("))
        #expect(model.tla.contains("__SwiftTLA_UTF8_V1__C3A9"))
        #expect(model.tla.contains("] = FALSE /\\ "))
        #expect(model.tla.contains("] = TRUE /\\ "))
        #expect(model.tla.contains("\\subseteq DOMAIN"))
        #expect(model.tla.contains("in words : TRUE} /= {}"))
        #expect(model.tla.contains("in flags : TRUE} /= {}"))
    }

    @Test func aFiniteEnumUsesFormalOrderInsteadOfDeclarationOrder() throws {
        let result = Gate.check(source: """
            @TLAModel struct Selection {
                enum Flag: String, CaseIterable { case last = "z", first = "a" }
                private(set) var chosen = Flag.last
                @Action mutating func take() { chosen = #choose(from: Set(Flag.allCases)) { _ in true } }
            }
            """, file: "Selection.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first).exported()
        #expect(model.tla.contains("IF \"a\" \\in "))
        #expect(model.tla.contains("THEN \"a\" ELSE \"z\""))
    }
}
