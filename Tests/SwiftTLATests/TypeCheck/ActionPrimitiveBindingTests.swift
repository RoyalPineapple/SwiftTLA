import SwiftTLAGateCore
import SwiftTLAExport
import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

struct ActionPrimitiveBindingTests {
    @Test("a model's `assert` is its own: `Swift.assert` and a method named `assert` are refused")
    func shadowedAndQualifiedAssertAreRefused() throws {
        let fixture = try String(contentsOf: testSourceFile("ActionPrimitiveBindingFixtures.swift"), encoding: .utf8)
        func swapped(_ statement: String, helper: String = "require") -> String {
            fixture.replacingOccurrences(of: "func require(_ condition:", with: "func \(helper)(_ condition:")
                .replacingOccurrences(of: "try #when(count == 0)\n        count += 1\n    }\n}\n\n@TLAModel\nstruct Labelled",
                    with: "\(statement)\n        count += 1\n    }\n}\n\n@TLAModel\nstruct Labelled")
        }
        // The module gate refuses both, at the call, when the model builds.
        func refusals(_ source: String) -> [String] {
            Gate.check(source: source, file: "Shadow.swift").diagnostics.map(\.message)
        }
        // `Swift.assert` is left out of release builds, so the check could not see it: the model writes `assert`.
        let qualified = swapped("Swift.assert(count == 0)")
        try #require(qualified.contains("Swift.assert(count == 0)"))
        let written = "Write `assert(condition)`: the model's `assert` is the one the check sees."
        #expect(refusals(qualified).contains { $0.contains(written) })
        // A method named `assert` would hide the model's own.
        let shadowed = swapped("assert(count == 0)", helper: "assert")
        let rename = "The model declares its own `assert`, which hides the model's `assert`. Rename that method."
        #expect(refusals(shadowed).contains { $0.contains(rename) })
    }

    @Test func ordinaryAndQualifiedGuardsReachTheSameState() throws {
        var ordinary = try UnqualifiedRequirementModel(configuredWith: .init())
        var qualified = try QualifiedRequirementModel(configuredWith: .init())
        #expect(try ordinary.enabledActions() == [.increment])
        #expect(try qualified.enabledActions() == [.increment])
        try ordinary.send(.increment)
        try qualified.send(.increment)
        #expect(ordinary.count == 1)
        #expect(qualified.count == 1)
        #expect(try ordinary.enabledActions().isEmpty)
        #expect(try qualified.enabledActions().isEmpty)
    }

    @Test func aLabelledModelHelperKeepsItsOwnBehavior() throws {
        var swift = LabelledRequirementHelperModel()
        swift.increment()
        #expect(swift.count == 8)
        var generated = try LabelledRequirementHelperModel(configuredWith: .init())
        try generated.send(.increment)
        #expect(generated.count == swift.count)
    }

    @Test(arguments: ["Redirect.assert(false)", "Swift.assert(false)"])
    func aTypeAndItsAliasAreNotThePrimitiveModule(_ call: String) throws {
        let source = """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct GuardModuleBinding {
            enum Redirect {
                static func assert(_ condition: Bool) {}
            }
            typealias Swift = Redirect
            private(set) var count: Int = 0

            @Action
            mutating func increment() {
                \(call)
                count += 1
            }
        }
        """
        do {
            _ = try CompiledModel(source: source, declarationNamed: "GuardModuleBinding")
            Issue.record("A model's nested type was treated as the Swift module")
        } catch let diagnostic as SourceParseDiagnostic {
            // The gate refuses the alias itself: every `Swift.` qualifier in the module can then name something else.
            if call.hasPrefix("Swift.") {
                #expect(diagnostic.source == "Swift", "\(diagnostic)")
                #expect(diagnostic.message.contains("`typealias Swift` shadows the `Swift` module qualifier"), "\(diagnostic)")
            }
        }
    }

    @Test("a model's own function named `require` leaves `#when` the model word")
    func anOwnRequireLeavesTheWordAlone() throws {
        let fixture = try String(contentsOf: testSourceFile("ActionPrimitiveBindingFixtures.swift"), encoding: .utf8)
        let module = try checkedModel(source: fixture, declaration: "QualifiedRequirementModel").exported()
        #expect(module.identifiers.actions.values.contains("increment"))
    }
}
