import Foundation
import GeneratedMachineDocumentation
import SwiftTLA
import SwiftTLANativeCompiler
import Testing

struct PreferredLevelStartTests {
    @Test("Public memberwise construction, preferred start, and selected legal starts retain their own values")
    func storedAndPreferredDefaults() throws {
        typealias Model = PreferredLevelStart
        let level: WritableKeyPath<Model.State, Int> = \Model.State.level
        let stored = Model.State(level: 1)
        let preferredState = Model.State.initial
        var edited = preferredState
        edited[keyPath: level] = 3
        #expect(stored == .init(level: 1, enabled: true))
        #expect(preferredState == .init(level: 1, enabled: false))
        #expect(edited == .init(level: 3, enabled: false))
        #expect(Model.State.fieldIdentities[level]?.formalName == "Level")

        let starts = try Model.Machine.initialMachines()
        #expect(starts.map { $0.state[keyPath: level] }.sorted() == [0, 1, 2])
        #expect(starts.allSatisfy { !$0.state.enabled })
        let preferred = try Model.Machine.makeMachine()
        #expect(preferred.state == preferredState)
        #expect(try Model.Machine.makeMachine(preferredState).snapshot == preferred.snapshot)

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
            try Model.Machine.makeMachine(edited)
        }
    }

    @Test("Scoped and header initial domains spell the same independent three-start Init")
    func initialDomainSourceFormsAgree() throws {
        let source = try modelSource()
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

    @Test("Header and scoped initial domains cannot both register State", arguments: ["0...2", "1...2"])
    func rejectsOverlappingInitialDomains(headerDomain: String) throws {
        let source = try modelSource()
        _ = try CompiledModel(source: source, declarationNamed: "PreferredLevelStart")
        let header = "#spec(State.self, actions: Action.self)"
        try #require(source.contains(header))
        let conflicting = source.replacingOccurrences(of: header, with:
            "#spec(State.self, actions: Action.self, initially: .init(level: \(headerDomain)))")
        do {
            _ = try CompiledModel(source: conflicting, declarationNamed: "PreferredLevelStart")
            Issue.record("Expected competing initial domain registrations to fail")
        } catch {
            let diagnostic = String(describing: error)
            #expect(diagnostic.contains("Bind the initial state once in the enclosing specification scope."))
            #expect(diagnostic.contains("let state = State.initially"))
        }
    }

    private func modelSource() throws -> String {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/GeneratedMachineDocumentation/PreferredLevelStart.swift")
        return try String(contentsOf: path, encoding: .utf8)
    }
}
