import SwiftTLA
import Testing

struct EnabledStateViewTests {
    private typealias Machine = EnabledStateViewFixture.Machine

    @Test(arguments: [("directReady", "DirectEnabled"), ("indirectReady", "IndirectEnabled")])
    func renamedViewReadsTheSelectedSnapshot(swiftName: String, formalName: String) throws {
        #expect(Machine._viewNames == ["directReady", "indirectReady"])
        #expect(Machine._formalViewNames == ["DirectEnabled", "IndirectEnabled"])
        let request = CheckRequest<Machine>(swiftName, checking: [], view: swiftName)
        #expect(request.selectedViewName == swiftName)
        #expect(request.selectedViewOperator == formalName)

        let original = try Machine.makeMachine()
        let start = original.snapshot
        var changed = original
        try changed.step(.consume)
        let used = changed.snapshot
        #expect(start.state.ready && !used.state.ready)
        #expect(try original.isEnabled(.consume))
        #expect(try !changed.isEnabled(.consume))

        // The projection's snapshot can differ from the machine that supplies its configuration.
        let token = try #require(TLAStateProjection.Token(validating: "View"))
        let before = try request.formalIdentityProjection(of: start, using: changed, atLevel: 1)
        let after = try request.formalIdentityProjection(of: used, using: original, atLevel: 2)
        #expect(before.value(for: token) == .bool(true))
        #expect(after.value(for: token) == .bool(false))
        #expect(original.snapshot == start)
        #expect(changed.snapshot == used)

        let graph = try request.explore(maximumStates: 3)
        #expect(graph.transitions.count == 2)
        #expect(Set(graph.transitions.keys.map(\.state.ready)) == [true, false])
    }
}
