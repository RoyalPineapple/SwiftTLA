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
    @Test("a model's own `assert` is refused where the reader would take it for Swift's")
    func shadowedAssertIsRejectedBySourceCompilerAndMacro() throws {
        let (name, module) = ("assert", "Swift")
        let fixture = try String(contentsOf: testSourceFile("ActionPrimitiveBindingFixtures.swift"), encoding: .utf8)
        let qualified = fixture.replacingOccurrences(of: "func require(_ condition:", with: "func \(name)(_ condition:")
            .replacingOccurrences(of: "try #when(count == 0)\n        count += 1\n    }\n}\n\n@TLAModel\nstruct Labelled",
                with: "\(module).\(name)(count == 0)\n        count += 1\n    }\n}\n\n@TLAModel\nstruct Labelled")
        try #require(qualified.contains("\(module).\(name)(count == 0)"))
        let positive = try checkedModel(source: qualified, declaration: "QualifiedRequirementModel").exported()
        #expect(positive.identifiers.actions.values.contains("increment"))
        #expect(positive.tla.contains("increment_defined == count = 0"))

        let mutant = qualified.replacingOccurrences(of: "\(module).\(name)(count == 0)", with: "\(name)(false)")
        try #require(mutant != qualified)
        let remedy = "Write `\(module).\(name)(...)` to name the model primitive."
        let refused = Gate.check(source: mutant, file: "Shadow.swift")
        #expect(refused.diagnostics.contains { $0.message.contains(remedy) })
        do {
            _ = try CompiledModel(source: mutant, declarationNamed: "QualifiedRequirementModel")
            Issue.record("A nonmutating model member was reinterpreted as a primitive")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.source == name)
            #expect(diagnostic.message.contains("'\(name)' is declared in this scope"))
            #expect(diagnostic.nextSafeAction == remedy)
        }

        let file = Parser.parse(source: mutant)
        let declaration = try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == "QualifiedRequirementModel" })
        let attribute = try #require(declaration.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext()
        let members = try MacroExpansionHost.ModelMacro.expansion(of: attribute, providingMembersOf: declaration,
            conformingTo: [], in: context)
        #expect(members.isEmpty)
        #expect(context.diagnostics.contains { $0.message.contains(remedy) })
    }

    @Test func ordinaryAndQualifiedGuardsReachTheSameState() throws {
        var ordinary = try UnqualifiedRequirementModel.Machine.makeMachine()
        var qualified = try QualifiedRequirementModel.Machine.makeMachine()
        #expect(try ordinary.enabledActions() == [.increment])
        #expect(try qualified.enabledActions() == [.increment])
        try ordinary.send(.increment)
        try qualified.send(.increment)
        #expect(ordinary.state.count == 1)
        #expect(qualified.state.count == 1)
        #expect(try ordinary.enabledActions().isEmpty)
        #expect(try qualified.enabledActions().isEmpty)
    }

    @Test func aLabelledModelHelperKeepsItsOwnBehavior() throws {
        var swift = LabelledRequirementHelperModel()
        swift.increment()
        #expect(swift.count == 8)
        var generated = try LabelledRequirementHelperModel.Machine.makeMachine()
        try generated.send(.increment)
        #expect(generated.state.count == swift.count)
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
            var count: Int = 0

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
            if call.hasPrefix("Swift.") {
                #expect(diagnostic.source == "Swift.assert")
                #expect(diagnostic.nextSafeAction == "Rename that declaration to use the `Swift` module qualifier.")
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
