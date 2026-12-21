import SwiftTLAGateCore
import SwiftTLAExport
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
        let actual = try checkedModel(source: text, declaration: "CollectionMemberBindingModel").exported()
        let control = try checkedModel(source: explicit, declaration: "CollectionMemberBindingModel").exported()
        #expect(actual.tla == control.tla)
        #expect(actual.tla.contains("setResult' = Set(<<2, 4>>)"))
        #expect(actual.tla.contains("arrayResult' = Array(<<2, 4>>)"))
        #expect(actual.tla.contains("setResult' = {2, 4}"))
        #expect(actual.tla.contains("arrayResult' = <<2, 4>>"))
        let shadowed = text.replacingOccurrences(of: "struct CollectionMemberBindingModel {",
            with: "struct CollectionMemberBindingModel { typealias Swift = Int")
        #expect(!Gate.check(source: shadowed, file: "Shadowed.swift").diagnostics.isEmpty)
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
        #expect(members["violatedInvariants"]?.contains("Swift.Set(Property.allCases)") == true)
    }
}
