import Foundation
import Testing
import SwiftTLA

/// The machine stores the author's public types and checks projection from formal collection computations.
@Suite("Authored storage")
struct AuthoredStorageTests {
    private typealias Model = AuthoredStorageModel

    @Test("Generated code keeps authored records and checks commits to the enum-keyed dictionary")
    func generatedCodeChecksTheEnumKeyedDictionaryProjection() throws {
        let members = try generatedMemberSources(of: "AuthoredStorageModel", in: "AuthoredStorageFixtures.swift")
        #expect(!members.isEmpty)
        for (name, source) in members {
            #expect(!source.contains("NativeRecord"), "\(name) declares or uses a mirror record")
        }
        let updates = try #require(members["_Updates"])
        let application = try #require(updates.split(separator: "\n").first { $0.contains("Snapshot(state: State(") })
        let fields = application.components(separatedBy: "links:")
        try #require(fields.count == 2, "\(application)")
        #expect(!fields[0].contains("checkedProjection("))
        #expect(fields[1].contains("checkedProjection("))
    }

    @Test("Authored string equality uses Swift canonical equivalence and keeps the formal boundary checked")
    func authoredStringEquality() throws {
        let members = try generatedMemberSources(of: "AuthoredStringModel", in: "AuthoredStringFixtures.swift")
        #expect(!members.isEmpty)
        let generated = members.values.joined(separator: "\n")
        #expect(generated.contains("SwiftTLA._nativeAuthoredStringsEqual("))
        #expect(generated.split(separator: "\n").contains {
            $0.contains("_nativeAuthoredStringsEqual(") && $0.contains("configuration.")
        })
        #expect(!generated.contains("checkedProjection("))
        let compact = generated.filter { !$0.isWhitespace && $0 != "`" }
        let selectedRead = "_selectedInitial.map{SwiftTLA._NativeString(sourceString:$0.label)}"
        #expect(compact.contains(selectedRead))
        #expect(!compact.contains("try" + selectedRead))

        let composed = "é"
        let decomposed = "e\u{301}"
        let configuration = try AuthoredStringModel.Configuration(needle: decomposed)
        let composedConfiguration = try AuthoredStringModel.Configuration(needle: composed)
        #expect(configuration == composedConfiguration)
        #expect(Set([configuration, composedConfiguration]).count == 1)
        var machine = try AuthoredStringModel.Machine.makeMachine(configuration: configuration)
        var equivalentState = machine.state
        equivalentState.label = decomposed
        #expect(machine.state == equivalentState)
        #expect(Set([machine.state, equivalentState]).count == 1)
        #expect(machine.configuration.needle.utf8.elementsEqual(decomposed.utf8))
        #expect(machine.state.label.utf8.elementsEqual(composed.utf8))
        let selected = try AuthoredStringModel.Machine.makeMachine(machine.state, configuration: configuration)
        #expect(selected.snapshot == machine.snapshot)
        try machine.send(.advance)
        #expect(machine.state.advanced)
        #expect(machine.state.label.utf8.elementsEqual(composed.utf8))
        #expect(machine.state.raw.formalString.utf8.elementsEqual(decomposed.utf8))
        #expect(throws: TLAStateProjectionDiagnostic.self) { try machine.send(.importRaw) }
        #expect(machine.state.label.utf8.elementsEqual(composed.utf8))
    }

    private func state(_ label: String, _ count: Int, a: Set<Model.Node>, b: Set<Model.Node>) -> Model.State {
        Model.State(note: Model.Note(label: label, count: count),
                    counts: [1: count == 1 ? 1 : 0, 2: count == 2 ? 1 : 0],
                    links: [.a: a, .b: b])
    }

    @Test("The reachable states are the hand-derived ones")
    func reachableStates() throws {
        // Hand-derived: one write of x or y (each counted once) or one mark with t, which counts nothing,
        // and each node may link to b once.
        var expected: [Model.State] = []
        for (label, count) in [("start", 0), ("x", 1), ("y", 2), ("t", 3)] {
            for a: Set<Model.Node> in [[], [.b]] {
                for b: Set<Model.Node> in [[], [.b]] { expected.append(state(label, count, a: a, b: b)) }
            }
        }
        let initial = try Model.Machine.makeMachine()
        #expect(initial.state == state("start", 0, a: [], b: []))
        var reached = [initial]
        var index = 0
        while index < reached.count {
            let machine = reached[index]
            index += 1
            #expect(try machine.violatedInvariants(atLevel: 0).isEmpty)
            for (_, successor) in try machine.successors() where !reached.contains(where: { $0.state == successor.state }) {
                reached.append(successor)
            }
        }
        #expect(reached.count == expected.count)
        for state in expected {
            #expect(reached.contains { $0.state == state }, "missing \(state)")
        }
    }

    @Test("Distinct reachable states, and distinct tuples of formal dictionaries, hash apart")
    func seenStateKeysHashApart() throws {
        // A seen-state set probes by hash; equal hashes for distinct keys make each probe compare in full.
        var reached = [try Model.Machine.makeMachine()]
        var index = 0
        while index < reached.count {
            let machine = reached[index]
            index += 1
            for (_, successor) in try machine.successors() where !reached.contains(where: { $0.state == successor.state }) {
                reached.append(successor)
            }
        }
        #expect(Set(reached.map(\.snapshot.hashValue)).count == reached.count)
        // A VIEW of two ledgers is a Pair of formal dictionaries (nano-medium's seen-state key).
        let keys = (0..<64).map { value in
            Pair<FormalDictionary<Int, Int>, FormalDictionary<Int, Int>>(
                first: [0: value % 8, 1: value / 8], second: [value: 1])
        }
        #expect(Set(keys).count == keys.count)
        #expect(Set(keys.map(\.hashValue)).count == keys.count)
    }

    @Test("A payload record is the action's own argument")
    func payloadIsTheAuthoredRecord() throws {
        let initial = try Model.Machine.makeMachine()
        let written = try initial.successors(for: .write(note: Model.Note(label: "y", count: 2)))
        #expect(written.map(\.state) == [state("y", 2, a: [], b: [])])
        #expect(try initial.successors(for: .write(note: Model.Note(label: "z", count: 2))).isEmpty)
        #expect(try initial.successors(for: .link(from: .a)).map(\.state.links) == [[.a: [.b], .b: []]])
        #expect(try initial.successors(for: .mark(tag: Model.Tag(name: "t"))).map(\.state.note) == [Model.Note(label: "t", count: 3)])
        #expect(try initial.successors(for: .mark(tag: Model.Tag(name: "u"))).isEmpty)
    }
}
