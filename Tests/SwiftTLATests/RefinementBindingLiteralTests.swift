import Testing
@testable import SwiftTLA
@testable import SwiftTLANativeCompiler

/// A refinement passes an enum literal to the abstract model as a value of that enum, whatever its formal encoding.
struct RefinementBindingLiteralTests {
    /// `Node.other` encodes to the model value `other` (`.constant`). The abstract model's `other` field is a `Node`.
    private static let source = #"""
        @TLAModel
        enum ConstantBindingModel {
            enum Node: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
                case n1, other
                static let finiteValues = allCases
                static var defaultValue: Self { .n1 }
                var tlaValue: TLAValue { .constant(rawValue) }
            }
            struct State { var owner: Node = Node.n1 }
            enum Action: String, CaseIterable, Sendable { case hand }
            static var spec: TLASpec {
                #spec(State.self, actions: Action.self) { state in
                    Do(Action.hand) { state.owner.set(Node.other) }
                    let abstract = Instance(of: AbstractOwnerModel.Machine.self) {
                        Bind(\.other, to: Node.other)
                    }
                    Refinement("Refinement", instance: abstract) {
                        Map(\.owner, from: state.owner)
                    }
                }
            }
        }
        """#

    @Test("Bind(to:) passes a constant-encoded enum literal as the enum, not as a model value")
    func bindsConstantEncodedEnumLiteral() throws {
        let swift = try CompiledModel(source: Self.source, declarationNamed: "ConstantBindingModel")
            .nativeMembers().map(\.description).joined(separator: "\n")
        // Hand-written expectation: the abstract configuration receives the enum case.
        #expect(swift.contains("other: Node.`other`"))
        #expect(!swift.contains("_ModelValue.other"))
        #expect(!swift.contains("_ModelValue.`other`"))
    }
}
