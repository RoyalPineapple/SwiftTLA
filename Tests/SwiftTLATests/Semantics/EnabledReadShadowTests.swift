import SwiftTLA
import SwiftTLAMacros
import Testing

@TLAModel
private struct ShadowedReadiness {
    private(set) var seen = true

    @Action mutating func tick() { seen = false }
    var ready: Bool { isEnabled(.action(.tick)) }
    var isEmpty: Bool { ready }

    @Action mutating func record(@In(Set([false, true])) ready: Bool) { seen = ready }

    @Action mutating func remember() {
        let ready = false
        seen = ready
    }

    @Action mutating func inspect() { seen = Set<Bool>([false]).isEmpty }

    @Invariant var distinctBindings: Bool {
        Set<Bool>([false]).contains { ready in self.ready && !ready } && isEmpty
    }
}

struct EnabledReadShadowTests {
    @Test func onlyTheModelGetterQueriesReadiness() throws {
        let root = try ShadowedReadiness.makeMachine()
        #expect(try root.successors(for: .record(ready: false)).map(\.seen) == [false])
        #expect(try root.successors(for: .remember).map(\.seen) == [false])
        #expect(try root.successors(for: .inspect).map(\.seen) == [false])
        #expect(try root.violatedInvariants(checking: [.distinctBindings], atLevel: 1).isEmpty)
    }
}
