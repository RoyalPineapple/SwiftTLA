import SwiftTLAGateCore
import Testing

struct ModelMacroDiscoveryTests {
    private let macro = """
        @attached(member, names: arbitrary)
        @attached(memberAttribute)
        @attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel, names: named(init))
        macro Custom() = #externalMacro(module: "ModelTools", type: "Models.ModelMacro")
        """
    private let plugin = "@main @TLAModelPlugin() struct Models {}"
    private let model = """
        @Custom struct Outer {
            @Custom struct Inner {
                fileprivate(set) var value = 0
                @Action mutating func reset() { value = 0 }
            }
            @Owned private(set) var inner = Inner()
            @Action mutating func reset() { inner.reset() }
        }
        """

    @Test func aDirectPluginDependencyCanNameItsMacroAcrossFiles() throws {
        let result = Gate.check(sources: [("Models.swift", model), ("Macro.swift", macro)],
            libraries: ["ModelTools": [("Plugin.swift", plugin)]])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(result.declarations.map(\.record.name) == ["Outer", "Outer.Inner"])
    }

    @Test func aCustomModelGetsTheSameStateDiagnostics() {
        let result = Gate.check(sources: [("Models.swift", "@Custom struct Bad { var value = 0 }"), ("Macro.swift", macro)],
            libraries: ["ModelTools": [("Plugin.swift", plugin)]])
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.span.file == "Models.swift" && $0.message.contains("private(set)") })
    }

    @Test func aSpellingAloneNeverRegistersAModel() {
        let source = "@PortModel struct Counter { private(set) var value = 0; @Action mutating func tick() { value += 1 } }"
        let other = #"macro PortModel() = #externalMacro(module: "Unrelated", type: "Models.ModelMacro")"#
        let result = Gate.check(sources: [("Counter.swift", source), ("Macro.swift", other)],
            libraries: ["ModelTools": [("Plugin.swift", plugin)]])
        #expect(result.declarations.isEmpty)
        #expect(result.models.isEmpty)
    }

    @Test func aSimilarMacroFromAnotherPluginDoesNotMarkAModel() {
        let sources = [("Models.swift", model), ("Macro.swift", macro)]
        for (module, source) in [
            ("OtherTools", plugin),
            ("ModelTools", "@main struct Models {}"),
            ("ModelTools", "@main @TLAModelPlugin() struct Other {}")
        ] {
            let result = Gate.check(sources: sources, libraries: [module: [("Plugin.swift", source)]])
            #expect(result.models.isEmpty)
        }
    }
}
