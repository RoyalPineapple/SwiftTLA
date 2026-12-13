import Foundation
import SwiftTLA
import Testing
@testable import SwiftTLANativeCompiler

/// The compiler's output is a function of the model's structure. Comments, whitespace and the
/// model's place in its file change nothing it generates or exports, and compiling the same model
/// again, in this process or another, gives the same output.
@Suite("Compiler output ignores source layout")
struct SourceLayoutIndependentOutputTests {
    static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("SourceLayoutIndependentOutputFixtures.swift")

    static func fixtureSource() throws -> String { try String(contentsOf: fixture, encoding: .utf8) }

    /// The generated Swift members and the exported TLA+ bundle (modules and `.cfg`).
    ///
    /// Normalize the moving coordinates of authored diagnostics. Keep their source files,
    /// portable file IDs and arm keys in the output comparison.
    static func output(_ source: String) throws -> (swift: String, tla: TLAModuleBundle) {
        let model = try CompiledModel(source: source, declarationNamed: "SourceLayoutModel")
        let swift = try model.nativeMembers().map(\.description).joined(separator: "\n")
            .replacingOccurrences(of: #"(\.init\(file: "[^"]*"), line: \d+, column: \d+, endLine: \d+, endColumn: \d+(, fileID: "[^"]*"\))"#,
                with: "$1, line: 0, column: 0, endLine: 0, endColumn: 0$2", options: .regularExpression)
        return (swift, try model.render().tlaBundle)
    }

    @Test("comments and whitespace before the model, between its members and inside expressions change no output")
    func commentsAndWhitespace() throws {
        let source = try Self.fixtureSource()
        let plain = try Self.output(source)
        #expect(plain.swift.contains(
            #".init(file: "<source>", line: 0, column: 0, endLine: 0, endColumn: 0, fileID: "SourceLayoutModel/<source>")"#))
        let layouts = [
            source.replacingOccurrences(of: "\n", with: " // a trailing comment\n\n"),
            source.replacingOccurrences(of: "(", with: "( /* inside an expression */ "),
            source.replacingOccurrences(of: "@TLAModel", with: "/// A documented model.\n// More.\n@TLAModel")
                .replacingOccurrences(of: "    ", with: "\t"),
        ]
        for layout in layouts {
            let other = try Self.output(layout)
            #expect(plain.swift == other.swift)
            #expect(plain.tla == other.tla)
        }
    }

    @Test("the model at a later offset in a larger file gives the same output")
    func laterInLargerFile() throws {
        let source = try Self.fixtureSource()
        let unrelated = (0..<40).map { "struct Unrelated\($0) { var value = \($0) }\n" }.joined()
        let later = source.replacingOccurrences(of: "/// A binder", with: unrelated + "/// A binder")
        let plain = try Self.output(source), moved = try Self.output(later)
        #expect(plain.swift == moved.swift)
        #expect(plain.tla == moved.tla)
    }

    @Test("compiling the model twice in this process gives the same output")
    func twiceInOneProcess() throws {
        let source = try Self.fixtureSource()
        let first = try Self.output(source), second = try Self.output(source)
        #expect(first.swift == second.swift)
        #expect(first.tla == second.tla)
    }

    @Test("the macro plugin's process and this process compile the model to one identity")
    func pluginProcessAgrees() throws {
        let scenarios = try SourceLayoutModel.Machine.validationScenarios()
        let model = try CompiledModel(source: Self.fixtureSource(), declarationNamed: "SourceLayoutModel")
        #expect(!scenarios.isEmpty)
        for scenario in scenarios {
            #expect(scenario.compilationIdentity == model.program.identity.value)
        }
    }

    /// Paths below are written from the syntax tree by hand: the index of each node among its
    /// parent's present children, from `struct Tiny` down to the mapped closure. `struct Tiny`:
    /// member block 4; members 1; member 0; its declaration 0; `static var`: bindings 3; binding 0;
    /// accessor block 2; accessors 1; item 0; its expression 0; `#spec`: trailing closure 5;
    /// statements 1; item 0; its expression 0; `Assume(…)`: arguments 2; argument 0; its expression
    /// 0; the unfolded `… == …`: elements 0; element 0; `SequenceMapping(…)`: trailing closure 4.
    @Test("a compiler-generated binder is named by its path in the model")
    func handWrittenName() throws {
        let tiny = """
            @TLAModel
            struct Tiny {
                static var spec: TLASpec {
                    #spec("Tiny") {
                        Assume(SequenceMapping(length: 2) { index in index.expr * 2 } == [2, 4])
                        let checks = Validation {}.checkingDeadlock(false)
                        checks
                    }
                }
            }
            """
        let expected = "__binder_4_1_0_0_3_0_2_1_0_0_5_1_0_0_2_0_0_0_0_4_e0"
        let model = try CompiledModel(source: "// Leading text moves every offset.\n" + tiny, declarationNamed: "Tiny")
        let tla = try model.render().tlaBundle.root.tla
        #expect(tla.contains(expected), "\(tla)")
        #expect(!tla.contains("SpecParser"))
    }
}
