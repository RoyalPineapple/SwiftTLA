import SwiftTLA
import Testing

struct ConfiguredWideIntegerOutcomeTests {
    @Test("Configured output retains successful wide additions")
    func wideValuesCommit() throws {
        var machine = try ConfiguredWideIntegerSuccessModel.makeMachine()
        try machine.send(.add)
        #expect(machine.state.small == 2_147_483_648)
        #expect(machine.state.maximum == Int.max)
        #expect(machine.state.committed)
        let rendered = try ConfiguredWideIntegerSuccessModel.render()
        try retainConfiguredOutput(rendered)
        let direct = try ConfiguredWideIntegerSuccessModel.spec.compile().render()
        try #require(direct.tlaBundle.usesConfiguredInt64)
        #expect(direct.tlaBundle.files == rendered.tlaBundle.files)
        #expect(rendered.invariantNames.contains("CommittedValues"))
    }

    @Test("Configured output selects checking for a reached wide addition overflow")
    func wideOverflowSelectsEvaluationChecking() throws {
        let rendered = try GeneratedMixedPrefixOverflowModel.render()
        try retainConfiguredOutput(rendered)
        let direct = try GeneratedMixedPrefixOverflowModel.spec.compile().render()
        try #require(direct.tlaBundle.usesConfiguredInt64)
        #expect(direct.tlaBundle.files == rendered.tlaBundle.files)
        #expect(rendered.intrinsicInvariantNames.count == 1)
    }

    @Test("Linked integer refinements interpret mathematical state substitutions")
    func integerRefinementSubstitutions() throws {
        let source = try GeneratedMixedPrefixOverflowModel.render()
        let linked = try source.addingGeneratedRefinement("Projected", instance: "projected",
            of: ConfiguredWideIntegerSuccessModel.self, configuration: .init(),
            parameters: [], state: [(\ConfiguredWideIntegerSuccessModel.State.small, "0"),
                                    (\ConfiguredWideIntegerSuccessModel.State.maximum, "limit"),
                                    (\ConfiguredWideIntegerSuccessModel.State.committed, "flag")])
        let abstract = try #require(linked.tlaBundle.imports.first { $0.name == "ConfiguredWideIntegerSuccess" })
        #expect(linked.tlaBundle.root.tla.contains("small <- (0)"))
        #expect(abstract.tla.contains("small = 0"))
        #expect(!abstract.tla.contains(ConfiguredInt64.declaration))
        #expect(!linked.tlaBundle.usesConfiguredInt64)
    }

    private func retainConfiguredOutput(_ rendered: RenderedSpecification) throws {
        try #require(rendered.tlaBundle.usesConfiguredInt64)
        for file in rendered.tlaBundle.files {
            let stem = file.name.hasSuffix(".tla") ? String(file.name.dropLast(4)) : file.name
            Attachment.record(Array(file.tla.utf8), named: "\(stem).tla")
            if let cfg = file.cfg {
                Attachment.record(Array(cfg.utf8), named: "\(stem).cfg")
            }
        }
        _ = try #require(rendered.tlaBundle.root.cfg)
    }
}
