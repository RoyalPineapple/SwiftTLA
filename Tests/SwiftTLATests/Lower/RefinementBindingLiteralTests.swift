import enum SwiftTLAGateCore.Gate
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

/// A refinement passes an enum literal to the abstract model as a value of that enum, whatever its formal encoding.
struct RefinementBindingLiteralTests {
    /// `Node.other` encodes to the model value `other` (`.constant`). The abstract model's `other` field is a `Node`.
    /// The refined model and the enum both models use, in another file of the same target.
    private static let abstract = #"""
        @TLAShared enum Node: CaseIterable, Sendable {
            case n1, other
        }

        @TLAModel(refinementTarget: true)
        struct AbstractOwnerModel {
            let other: Node
            private(set) var owner: Node = Node.n1
            @Action mutating func hand() { owner = other }
        }
        """#

    private static let source = #"""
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
        // The refined model is another declaration of the target, so the build plugin writes the members.
        // The plugin asks the macro's question of each declaration, with the same standard library, to find those.
        let result = Gate.check(sources: [("Model.swift", Self.abstract + "\n" + Self.source)],
            attachedImports: ModelSourceCompiler.standardImports)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let swift = try MacroExpansionHost.importedMembers(result.importedModels, module: "Client",
            libraries: result.importedFiles, siblings: result.siblingFiles)
        try #require(swift.contains("ConstantBindingModel"), "\(result.importedModels.map(\.record.name))")
        // The machine maps a state through the author's own `refinement` getter, so the abstract model receives
        // `Node.other` as the author wrote it: an enum value, whatever the case's formal encoding.
        #expect(swift.contains("{ (state: Self) in state.refinement }"), "\(swift)")
        #expect(swift.contains("let other: Node"), "\(swift)")
        #expect(!swift.contains("_ModelValue.other"))
        #expect(!swift.contains("_ModelValue.`other`"))
    }
}
