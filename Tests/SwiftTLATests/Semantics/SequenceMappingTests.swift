import Foundation
import ModelRunSupport
import Testing
import UpstreamParity
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("Typed sequence mapping")
struct SequenceMappingTests {
    @Test("one-based mapping preserves order in compiled, generated, and rendered semantics")
    func oneBasedMapping() throws {
        let scenario = AssumptionCheck("mapped", model: SequenceMappingFixture._modelDeclarationName,
                                       compilationIdentity: SequenceMappingFixture._compilationIdentity,
                                       evaluate: { try SequenceMappingFixture.evaluateAssumptions() })
        #expect(try scenario.evaluateAssumptions().satisfied)
        let rendered = try checkedAssumptions(scenario, in: "SequenceMappingFixtures.swift").tlaBundle.tla
        // Swift's `(1...3).map` exports as a function over `1..n`, where n is the range's count computed from its bounds.
        #expect(rendered.contains("1.."))
        #expect(rendered.contains("|->"))
    }

    @Test("an initial mapping over a configured length equals plain Swift's map over one through the length",
          arguments: [1, 2, 7])
    func configuredInitialArrays(length: Int) throws {
        let machine = ModelRun(ConfiguredSequenceMapping(length: length, scale: 3))
        let indices = Array(1...length)
        #expect(machine.state.scaled == indices.map { $0 * 3 })
        #expect(machine.state.even == indices.map { $0 % 2 == 0 })
    }

    @Test("The authored initializer builds both mapped arrays once and the generated state takes them directly")
    func directInitialArray() throws {
        let members = try compiledFixture(ConfiguredSequenceMapping.self, in: "SequenceMappingFixtures.swift").nativeMembers()
        let initial = try #require(members.lazy.compactMap { InitialStatesFinder.find(in: $0) }.first)
        let body = initial.description
        let build = "let _model = ConfiguredSequenceMapping(length: configuration.`length`, scale: configuration.`scale`)"
        #expect(body.components(separatedBy: build).count == 2)
        #expect(body.contains("let _start = State(scaled: _model.scaled, even: _model.even, total: _model.total)"))
        for helper in ["sequenceElements(", "integerRange(", "_nativeSequenceElements(", "_nativeIntegerRange(",
                       "_nativeSequenceOffsets(", "_nativeMap(", ".sorted(", "Dictionary("] {
            #expect(!body.contains(helper), "\(helper)")
        }
    }
}
