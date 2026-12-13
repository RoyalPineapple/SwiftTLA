import Foundation
import GeneratedMachineDocumentation
import SwiftTLA
import SwiftTLANativeCompiler
import Testing

struct PreferredLevelStartTests {
    @Test("Public memberwise construction, preferred start, and selected legal starts retain their own values")
    func storedAndPreferredDefaults() throws {
        typealias Model = PreferredLevelStart
        let level: KeyPath<Model.State, Int> = \Model.State.level
        let stored = Model.State(level: 1)
        #expect(stored == .init(level: 1, enabled: true))
        #expect(Model.State.initial == .init(level: 1, enabled: false))
        #expect(Model.State.fieldIdentities[level]?.formalName == "Level")

        let starts = try Model.Machine.initialMachines()
        #expect(starts.map { $0.state[keyPath: level] }.sorted() == [0, 1, 2])
        #expect(starts.allSatisfy { !$0.state.enabled })
        let preferred = try Model.Machine.makeMachine()
        #expect(preferred.state == Model.State.initial)
        #expect(try Model.Machine.makeMachine(Model.State.initial).snapshot == preferred.snapshot)

        let formalLevel = try #require(TLAStateProjection.Token(validating: "Level"))
        let formalEnabled = try #require(TLAStateProjection.Token(validating: "enabled"))
        for start in starts {
            let selection = Model.State(level: start.state[keyPath: level], enabled: false)
            let selected = try Model.Machine.makeMachine(selection)
            #expect(selected.snapshot == start.snapshot)
            let projection = try selected.formalProjection(of: selected.snapshot)
            #expect(projection.value(for: formalLevel) == .int(selection.level))
            #expect(projection.value(for: formalEnabled) == .bool(false))
        }
        #expect(throws: GeneratedMachineError.invalidInitialState) { try Model.Machine.makeMachine(stored) }
        #expect(throws: GeneratedMachineError.invalidInitialState) {
            try Model.Machine.makeMachine(.init(level: 3, enabled: false))
        }
    }

    @Test("Scoped and header initial domains spell the same independent three-start Init")
    func initialDomainSourceFormsAgree() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/GeneratedMachineDocumentation/PreferredLevelStart.swift")
        let source = try String(contentsOf: path, encoding: .utf8)
        let scoped = """
            #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
                        let state = State.initially(in: scope, level: .oneOf(IntRange(0, through: 2)))
            """
        try #require(source.contains(scoped))
        let header = source.replacingOccurrences(of: scoped,
            with: "#spec(State.self, actions: Action.self, initially: .init(level: 0...2)) { state in")
        let bundles = try [source, header].map {
            try CompiledModel(source: $0, declarationNamed: "PreferredLevelStart").render().tlaBundle
        }
        #expect(bundles[0].root == bundles[1].root)
        #expect(bundles[0].imports == bundles[1].imports)

        let lines = bundles[0].tla.split(separator: "\n", omittingEmptySubsequences: false)
        let start = try #require(lines.firstIndex { $0.hasPrefix("Init ==") })
        let predicate = lines[start...].prefix { !$0.isEmpty }.joined(separator: "\n")
        #expect(predicate.contains("Level \\in 0..2"))
        #expect(predicate.contains("enabled = FALSE"))
        #expect(!predicate.contains("Level = 1"))
        #expect(!predicate.contains("enabled = TRUE"))
    }
}
