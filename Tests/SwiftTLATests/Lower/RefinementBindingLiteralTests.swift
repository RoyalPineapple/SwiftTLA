import SwiftParser
import SwiftSyntaxMacroExpansion
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

/// A refinement passes an enum literal to the abstract model as a value of that enum, whatever its formal encoding.
struct RefinementBindingLiteralTests {
    /// `Node.other` encodes to the model value `other` (`.constant`). The abstract model's `other` field is a `Node`.
    private static let source = #"""
        enum Node: CaseIterable {
            case n1, other
        }

        @TLAModel(refinementTarget: true)
        struct AbstractOwnerModel {
            let other: Node
            private(set) var owner: Node = Node.n1
            @Action mutating func hand() { owner = other }
        }

        @TLAModel
        struct ConstantBindingModel {
            private(set) var owner: Node = Node.n1
            @Action mutating func hand() { owner = Node.other }
            @TLAName("Refinement") @Refinement
            var refinement: AbstractOwnerModel {
                AbstractOwnerModel(other: Node.other, owner: owner)
            }
        }
        """#

    @Test("A refinement configuration passes a constant-encoded enum literal as the enum, not as a model value")
    func bindsConstantEncodedEnumLiteral() throws {
        // The gate reads the refined model from the same target, as the build plugin does.
        let file = Parser.parse(source: Self.source)
        let context = BasicMacroExpansionContext()
        let swift = try MacroExpansionHost.expandEngineSource(file, target: [file], in: context)
        try #require(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
        // Hand-written expectation: the abstract configuration receives the enum case.
        #expect(swift.contains("other: { state in"))
        #expect(swift.contains("Node.`other`"))
        #expect(!swift.contains("_ModelValue.other"))
        #expect(!swift.contains("_ModelValue.`other`"))
    }
}
