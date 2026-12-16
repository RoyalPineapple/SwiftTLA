import SwiftTLA
import Testing

struct StructUnionShapeTests {
    @Test("An aliased union constructor retains its type through two collection maps")
    func aliasedUnionActionDomain() throws {
        var machine = try AliasedUnionActionDomain.Machine.makeMachine()
        #expect(try machine.enabledActions() == [.insert(entry: .first(.reference))])
        try machine.send(.insert(entry: .first(.reference)))
        #expect(machine.state.pending == [.first(.reference)])
    }

    @Test("A helper's declared result types its string and model-value branches")
    func helperResultContext() throws {
        let symbolic = try UnionResultInitialization.Machine.makeMachine(configuration: .init(useString: false))
        let textual = try UnionResultInitialization.Machine.makeMachine(configuration: .init(useString: true))
        #expect(symbolic.state.participants[1]?.tag.tlaValue == .constant("reference"))
        #expect(textual.state.participants[1]?.tag.tlaValue == .string("reference"))
    }

    @Test("An assigned sequence selects its union alternative before typing its elements")
    func nestedUnionSequenceAssignment() throws {
        var machine = try NestedUnionSequenceAssignment.Machine.makeMachine()
        #expect(machine.state.arguments == .second(.reference))
        try machine.send(.insert(key: 2, token: .reference))
        #expect(machine.state.arguments == .first([.first(2), .second(.reference)]))
        #expect(machine.state.arguments.tlaValue == .tuple([.int(2), .constant("reference")]))
    }
}

extension StructUnionShapeTests {
    @Test("A compound guard reads the payload only on the matching alternative")
    func presenceInGuard() throws {
        var machine = try NestedUnionPresence.Machine.makeMachine()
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
        var machine = try AnnotatedVertexSet.Machine.makeMachine()
        try machine.send(.insert(member: .a))
        #expect(machine.state.vertices == [[.first(.a), .second(1)]])
    }
}
