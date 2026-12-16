import Foundation
import SwiftTLA
import SwiftTLACompiler
import Testing

struct CollectionConstructorBindingTests {
    @Test func bareCollectionCallsUseTheirModelMethods() throws {
        var swift = CollectionMemberBindingModel()
        swift.members()
        #expect(swift.setResult == [7])
        #expect(swift.arrayResult == [8])

        var generated = try CollectionMemberBindingModel.Machine.makeMachine()
        try generated.send(.members)
        #expect(generated.state.setResult == swift.setResult)
        #expect(generated.state.arrayResult == swift.arrayResult)

        let text = try String(contentsOf: testSourceFile("CollectionConstructorBindingFixtures.swift"), encoding: .utf8)
        let explicit = text.replacingOccurrences(of: "setResult = Set([2, 4])", with: "setResult = self.Set([2, 4])")
            .replacingOccurrences(of: "arrayResult = Array([2, 4])", with: "arrayResult = self.Array([2, 4])")
        try #require(explicit != text)
        let actual = try CompiledModel(source: text, declarationNamed: "CollectionMemberBindingModel").render()
        let control = try CompiledModel(source: explicit, declarationNamed: "CollectionMemberBindingModel").render()
        #expect(actual.tlaBundle.root.tla == control.tlaBundle.root.tla)
    }

    @Test func moduleQualifiedConstructorsKeepTheirOwnBehavior() throws {
        var swift = CollectionMemberBindingModel()
        swift.standard()
        #expect(swift.setResult == [2, 4])
        #expect(swift.arrayResult == [2, 4])

        var generated = try CollectionMemberBindingModel.Machine.makeMachine()
        try generated.send(.standard)
        #expect(generated.state.setResult == swift.setResult)
        #expect(generated.state.arrayResult == swift.arrayResult)

        let members = try generatedMemberSources(of: "CollectionMemberBindingModel", in: "CollectionConstructorBindingFixtures.swift")
        #expect(members.values.contains { $0.contains("SwiftTLA._nativeSet([2, 4], as: Swift.Set<SwiftTLA.TLAValue.IntegerLiteralType>.self)") })
        #expect(members["violatedInvariants"]?.contains("Swift.Set(Property.allCases)") == true)
    }
}
