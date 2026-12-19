import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// A refinement passes an enum literal to the abstract model as a value of that enum, whatever its formal encoding.
struct RefinementBindingLiteralTests {
    /// `Node.other` encodes to the model value `other` (`.constant`). The abstract model's `other` field is a `Node`.
    private static let source = #"""
        @TLAModel
        struct ConstantBindingModel {
            enum Node: CaseIterable {
                case n1, other
            }
            var owner: Node = Node.n1
            @Action mutating func hand() { owner = Node.other }
            @TLAName("Refinement") @Refinement
            var refinement: (configuration: AbstractOwnerModel.Configuration, state: AbstractOwnerModel.State) {
                (configuration: .init(other: Node.other), state: .init(owner: owner))
            }
        }
        """#

    @Test("A refinement configuration passes a constant-encoded enum literal as the enum, not as a model value")
    func bindsConstantEncodedEnumLiteral() throws {
        let swift = try CompiledModel(fixtureSource: Self.source, declarationNamed: "ConstantBindingModel")
            .nativeMembers().map(\.description).joined(separator: "\n")
        // Hand-written expectation: the abstract configuration receives the enum case.
        #expect(swift.contains("other: Node.`other`"))
        #expect(!swift.contains("_ModelValue.other"))
        #expect(!swift.contains("_ModelValue.`other`"))
    }
}
