import Testing
@testable import SwiftTLA
import SwiftTLAMacros

/// The exported PlusCal file has the translator's standard layout: the algorithm in the module's
/// comment, then our translation between `\* BEGIN TRANSLATION` and `\* END TRANSLATION`.
@Suite("PlusCal file layout")
struct PlusCalFileLayoutTests {
    private enum ProcedureName: String, CaseIterable {
        case work
    }

    private func exportedFile() throws -> String {
        let output = Var<Int>("output")
        let algorithm = Algorithm("Layout") {
            Procedure(ProcedureName.work, parameters: Int.self, scoped: { value, _ in
                Do(TestControlLabel.enter) {
                    Assign(output, to: value.expr)
                    Return()
                }
            })
            Do(TestControlLabel.start) { Call(ProcedureName.work, with: 7) }
            Do(TestControlLabel.finished) { Stop() }
        }
        return try TLASpec("Layout") {
            FormalDefinition("Limit", parameters: [], body: .value(.int(7)))
            Variable(output, 0)
            algorithm
            Invariant("Bounded") {
                StateExpr.lessOrEqual(.variable("output"), .operatorApplication(.reference("Limit", arity: 0), []))
            }
        }.compile().productExport().plusCalBundle().root.tla
    }

    @Test("The translation follows the algorithm and precedes the properties")
    func sectionOrder() throws {
        let lines = try exportedFile().split(separator: "\n").map(String.init)
        let algorithm = try #require(lines.firstIndex { $0.hasPrefix("(*--algorithm") })
        let commentEnd = try #require(lines.firstIndex(of: "} *)"))
        let begin = try #require(lines.firstIndex(of: "\\* BEGIN TRANSLATION"))
        let end = try #require(lines.firstIndex(of: "\\* END TRANSLATION"))
        let limit = try #require(lines.firstIndex { $0.hasPrefix("Limit ==") })
        let property = try #require(lines.firstIndex { $0.hasPrefix("Bounded ==") })
        #expect(limit < algorithm)
        #expect(algorithm < commentEnd && commentEnd + 1 == begin && begin < end && end < property)
        let translation = lines[(begin + 1)..<end]
        for declaration in ["VARIABLES ", "Init ==", "Next ==", "Spec =="] {
            #expect(translation.contains { $0.hasPrefix(declaration) }, "missing \(declaration)")
        }
        #expect(translation.contains { $0.hasPrefix("VARIABLES ") && $0.contains("stack") })
    }

    @Test("Every operator of the exported file is defined once")
    func definedOnce() throws {
        let definitions = try exportedFile().split(separator: "\n").compactMap { line -> Substring? in
            guard line.first?.isWhitespace == false, let end = line.range(of: " ==") else { return nil }
            return line[..<end.lowerBound].prefix { $0 != "(" }
        }
        #expect(Set(definitions).count == definitions.count, "\(definitions)")
        #expect(definitions.contains("Init") && definitions.contains("Limit") && definitions.contains("Bounded"))
    }

    @Test("A declaration after the translation that the translation uses stays in the translation")
    func usedDeclarationStaysInTranslation() throws {
        let module = """
            ---- MODULE M ----
            EXTENDS Naturals

            CONSTANT N
            ASSUME N > 0

            VARIABLES x

            Limit == N

            Inv == x \\in 0..N

            Init ==
              /\\ x = 0
              /\\ Inv

            Next ==
              \\/ x' = Limit
              \\/ x' = 0

            Other == x = 0
            ====

            """
        let sections = try PlusCalTranslationSection.split(module: module,
            before: ["CONSTANT N", "ASSUME N > 0", "Limit == 1 + (N - 1)"],
            after: ["Inv == x \\in 0..N", "Other == x = 0"])
        #expect(sections.after == ["Other == x = 0"])
        #expect(sections.translation.joined(separator: "\n") == """
            VARIABLES x

            Inv == x \\in 0..N

            Init ==
              /\\ x = 0
              /\\ Inv

            Next ==
              \\/ x' = Limit
              \\/ x' = 0
            """)
    }

    @Test("The selected start and matching specification survive replacement of the translation")
    func selectedInitialDeclarationsStayOutsideTranslation() throws {
        let model = try compiledFixture(InvariantInitialStatesModel.self, in: "InvariantInitialStatesFixtures.swift")
        let plusCal = try model.render().plusCalBundle()
        let lines = plusCal.tla.split(separator: "\n")
        let begin = try #require(lines.firstIndex(of: "\\* BEGIN TRANSLATION"))
        let end = try #require(lines.firstIndex(of: "\\* END TRANSLATION"))
        let translation = lines[(begin + 1)..<end]
        let after = lines[(end + 1)...]
        #expect(translation.contains("Init =="))
        #expect(!translation.contains { $0.contains("AllowedInitial") })
        #expect(translation.contains("Spec =="))
        #expect(translation.contains("  /\\ Init"))
        let invariant = try #require(after.firstIndex { $0.hasPrefix("AllowedInitial ==") })
        let start = try #require(after.firstIndex(of: "__SwiftTLASelectedInit =="))
        let spec = try #require(after.firstIndex(of: "__SwiftTLASelectedSpec =="))
        #expect(invariant < start && start < spec)
        #expect(after[start..<spec].contains { $0.contains("AllowedInitial") })
        #expect(after[spec + 1] == "  /\\ __SwiftTLASelectedInit")
        #expect(plusCal.cfg.hasPrefix("SPECIFICATION __SwiftTLASelectedSpec\n"))
    }
}
