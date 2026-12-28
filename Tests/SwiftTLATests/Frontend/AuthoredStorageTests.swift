import Foundation
import Testing
import SwiftTLA

/// The machine stores and computes with the author's own Swift types.
@Suite("Authored storage")
struct AuthoredStorageTests {
    private typealias Model = AuthoredStorageModel

    @Test("Generated code computes with the authored records and enum-keyed dictionary, without projection")
    func generatedCodeComputesWithTheAuthoredTypes() throws {
        let model = try fixtureDeclaration(of: "AuthoredStorageModel", in: "AuthoredStorageFixtures.swift")
        let declarations = try fixtureMachineMembers(model)
        let authored = recordShapes(in: model)
        let generatedShapes = declarations.flatMap { recordShapes(in: $0) }
        for shape: Set<String> in [["label", "count"], ["name"]] {
            try #require(authored.contains(shape))
            #expect(!generatedShapes.contains(shape))
        }
        let members = generatedMemberSources(declarations)
        #expect(!members.isEmpty)
        // `mark` writes the note. Its successor is built from the model value the author's method returned (`_next`),
        // so it carries the stored dictionaries themselves.
        let mark = try #require(members["_visitSuccessors2"])
        let successor = try #require(mark.split(separator: "\n").first { $0.contains("Snapshot(state: State(") })
        #expect(successor.contains("State(note: _next.note, counts: _next.counts, links: _next.links)"), "\(successor)")
        let generated = members.values.joined(separator: "\n")
        #expect(!generated.contains("checkedProjection(") && !generated.contains("_nativeCheckedProjection("))
    }

    @Test("Machine strings are NFC: canonically equivalent spellings are one value")
    func authoredStringEquality() throws {
        let members = try generatedMemberSources(of: "AuthoredStringModel", in: "AuthoredStringFixtures.swift")
        #expect(!members.isEmpty)
        let generated = members.values.joined(separator: "\n")
        #expect(!generated.contains("checkedProjection(") && !generated.contains("_nativeCheckedProjection("))
        #expect(!generated.contains("_NativeString"))
        // Literals are written in NFC, whichever spelling the author typed.
        #expect(!generated.unicodeScalars.contains("\u{301}"))
        #expect(!generated.contains("\\u{301}"))

        let composed = "é"
        let decomposed = "e\u{301}"
        let configuration = AuthoredStringModel.Configuration(needle: decomposed)
        let composedConfiguration = AuthoredStringModel.Configuration(needle: composed)
        #expect(configuration == composedConfiguration)
        #expect(Set([configuration, composedConfiguration]).count == 1)

        var machine = try AuthoredStringModel.Machine.makeMachine(configuration: configuration)
        #expect(machine.state.label.utf8.elementsEqual(composed.utf8))
        var equivalentState = machine.state
        equivalentState.label = decomposed
        #expect(machine.state == equivalentState)
        #expect(Set([machine.state, equivalentState]).count == 1)
        let raw = AuthoredStringModel.Machine._machineForRefinement(equivalentState, configuration: configuration)
        let label = try #require(TLAStateProjection.Token(validating: "label"))
        #expect(try raw.formalProjection(of: raw.snapshot).value(for: label) == .string(composed))
        var formal = Hasher(), equivalentFormal = Hasher()
        String._formalHash(composed, into: &formal)
        String._formalHash(decomposed, into: &equivalentFormal)
        #expect(formal.finalize() == equivalentFormal.finalize())
        #expect(machine.state.label.tlaValue == decomposed.tlaValue)

        let selected = try AuthoredStringModel.Machine.makeMachine(equivalentState, configuration: configuration)
        #expect(selected.snapshot == machine.snapshot)
        #expect(selected.state.label.utf8.elementsEqual(composed.utf8))
        try machine.send(.advance)
        #expect(machine.state.advanced)
        let other = try AuthoredStringModel.Machine.makeMachine(configuration: .init(needle: "e"))
        #expect(try other.successors(for: .advance).isEmpty)
    }

    private func state(_ label: String, _ count: Int, a: Set<Model.Node>, b: Set<Model.Node>) -> Model.State {
        Model.State(note: Model.Note(label: label, count: count),
                    counts: [1: count == 1 ? 1 : 0, 2: count == 2 ? 1 : 0],
                    links: [.a: a, .b: b])
    }

    @Test("The hand-derived states are all reached and have distinct snapshot hashes")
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
        #expect(Set(reached.map(\.snapshot.hashValue)).count == reached.count)
    }

    @Test("Distinct ledger views hash apart")
    func ledgerViewKeysHashApart() {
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
