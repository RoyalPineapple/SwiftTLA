import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import Testing
@testable import SwiftTLAModelExpansion

@Suite("A model word expands to its SwiftTLA call and refuses a place where it has no meaning")
struct ModelWordPlacementTests {
    private static let words = MacroExpansionHost.macros.filter { ["when", "oneOf", "anyOf", "choose"].contains($0.key) }

    /// The source with the four words expanded as the generator host expands them, and the words' diagnostics.
    private func expand(_ source: String) -> (source: String, messages: [String]) {
        let file = Parser.parse(source: source)
        let context = BasicMacroExpansionContext()
        let expanded = file.expand(macroSpecs: Self.words, contextGenerator: { node in
            BasicMacroExpansionContext(sharingWith: context, lexicalContext: node.allMacroLexicalContexts())
        }, indentationWidth: .spaces(4))
        return (expanded.description, context.diagnostics.map(\.message))
    }

    @Test("each word expands to one call of its SwiftTLA function, with `try` left at the call")
    func expansions() {
        let (source, messages) = expand("""
            struct M {
                private(set) var ready = #anyOf(0...1)
                mutating func step() throws {
                    try #when(ready > 0)
                    let next = try #oneOf([1, 2])
                    ready = #choose(from: Set([next, 3])) { $0 > 1 }
                }
            }
            """)
        #expect(messages.isEmpty, "\(messages)")
        // swift-syntax formats the expansion, so the comparison ignores white space.
        let written = source.filter { !$0.isWhitespace }
        for expected in [
            "private(set)varready=(SwiftTLA._hasInitialBindings(Self.self)?SwiftTLA._takeInitialBinding():SwiftTLA._anyOf(0...1))",
            "trySwiftTLA._when(ready>0,\"ready>0doesnothold\")",
            "letnext=trySwiftTLA._oneOf([1,2],\"#oneOf([1,2])hasnovaluetochoose\")",
            "ready=SwiftTLA._choose(from:Set([next,3]),where:{$0>1})"
        ] {
            #expect(written.contains(expected), "\(source)")
        }
    }

    @Test("a word in a place with no meaning is refused in plain English", arguments: [
        ("@Invariant var holds: Bool { (try? #when(ready > 0)) != nil }",
         "`#when` is part of a step, and a property is a claim or a value, which takes no step. "
            + "Write it in an @Action, a @Step, an instance @Process, or a helper func they call."),
        ("@Temporal func eventually() -> TemporalProperty { _ = try? #oneOf([1]); return .always(true) }",
         "`#oneOf` is part of a step, and `eventually` is a claim (@Temporal), which takes no step. "
            + "Write it in an @Action, a @Step, an instance @Process, or a helper func they call."),
        ("init() { try! #when(true) }",
         "An `init` sets where the model starts, and `#when` refuses a step. "
            + "Write it in an @Action, a @Step, an instance @Process, or a helper func they call."),
        ("init() { ready = try! #oneOf([0, 1]) }",
         "An `init` sets where the model starts. Write `#anyOf(values)` for the values a state property starts from."),
        ("@Process private static func run() async throws { try #when(true) }",
         "A static process or an async procedure orders its steps. Write `#when` in an instance @Process or a step it awaits."),
        ("private func procedure() async throws { _ = try #oneOf([1]) }",
         "A static process or an async procedure orders its steps. Write `#oneOf` in an instance @Process or a step it awaits."),
        ("mutating func step() { ready = #anyOf(0...1) }",
         "`#anyOf` gives the values a state property starts from, and a step chooses with `try #oneOf(values)`. "
            + "Write it as the value of a stored state property, `private(set) var ready = #anyOf(0...1)`, "
            + "or in the model's `init`."),
        ("func pick() -> Int { #choose(from: [1, 2], { $0 > 1 }) }",
         "Write the test as a trailing closure: `#choose(from: members) { $0 > 1 }`.")
    ] as [(String, String)])
    func refusedPlacement(member: String, message: String) {
        let (_, messages) = expand("""
            struct M {
                private(set) var ready = 0
                \(member)
            }
            """)
        #expect(messages == [message])
    }

    @Test("a word outside a model struct is refused")
    func outsideModel() {
        let (_, messages) = expand("""
            func free() throws { try #when(true) }
            """)
        #expect(messages == [
            "`#when` is a model word. Write it in an @Action, a @Step, an instance @Process, or a helper func they call."
        ])
    }

    @Test("a word in a local closure or local function of a step, and in an extension, is accepted")
    func nestedPlacesAreAccepted() {
        let (_, messages) = expand("""
            struct M {
                private(set) var ready = 0
                mutating func step() throws {
                    let pick = { () throws -> Int in try #oneOf([1, 2]) }
                    func check() throws { try #when(ready == 0) }
                    try check()
                    ready = try pick()
                }
            }
            extension M {
                mutating func helper() throws { try #when(ready > 0) }
            }
            """)
        #expect(messages.isEmpty, "\(messages)")
    }
}
