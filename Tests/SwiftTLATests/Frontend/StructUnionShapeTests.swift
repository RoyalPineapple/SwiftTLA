import SwiftTLA
import Testing

struct StructUnionShapeTests {
    @Test("An aliased union constructor retains its type through two collection maps")
    func aliasedUnionActionDomain() throws {
        var machine = try AliasedUnionActionDomain.makeMachine()
        #expect(try machine.enabledActions() == [.insert(entry: .first(.reference))])
        try machine.send(.insert(entry: .first(.reference)))
        #expect(machine.state.pending == [.first(.reference)])
    }

    @Test("A helper's declared result types its string and model-value branches")
    func helperResultContext() throws {
        let symbolic = try UnionResultInitialization.makeMachine(configuration: .init(useString: false))
        let textual = try UnionResultInitialization.makeMachine(configuration: .init(useString: true))
        #expect(symbolic.state.participants[1]?.tag.tlaValue == .constant("reference"))
        let tag = try #require(textual.state.participants[1]?.tag)
        #expect(tag.secondValue?.value == "reference")
        #expect(tag.tlaValue == .record(["value": .string("reference")]))
        #expect(symbolic.state.participants[1]?.tag.tlaValue != tag.tlaValue)
    }

    @Test("An assigned sequence selects its union alternative before typing its elements")
    func nestedUnionSequenceAssignment() throws {
        var machine = try NestedUnionSequenceAssignment.makeMachine()
        #expect(machine.state.arguments == .second(.reference))
        try machine.send(.insert(key: 2, token: .reference))
        let entries = try #require(machine.state.arguments.firstValue?.entries)
        #expect(entries == [.first(.init(value: 2)), .second(.reference)])
        #expect(machine.state.arguments.tlaValue == .record([
            "entries": .tuple([.record(["value": .int(2)]), .constant("reference")])
        ]))
    }
}

extension StructUnionShapeTests {
    @Test("A compound guard reads the payload only on the matching alternative")
    func presenceInGuard() throws {
        var machine = try NestedUnionPresence.makeMachine()
        let before = machine.snapshot
        #expect(try machine.enabledActions() == [.read])
        try machine.send(.read)
        #expect(try machine.enabledActions() == [.reset])
        try machine.send(.reset)
        #expect(machine.snapshot == before)
    }
}

extension StructUnionShapeTests {
    @Test("An annotated sequence in a local let keeps its element type through a set insertion")
    func localSequence() throws {
        var machine = try AnnotatedVertexSet.makeMachine()
        try machine.send(.insert(member: .a))
        #expect(machine.state.vertices == [[.first(.a), .second(.init(value: 1))]])
    }
}
