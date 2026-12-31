import SwiftTLA
import Testing

struct EnabledReadShadowTests {
    @Test func onlyTheModelGetterQueriesReadiness() throws {
        let root = try ShadowedReadiness(configuredWith: .init())
        #expect(try root.successors(for: .record(ready: false)).map(\.seen) == [false])
        #expect(try root.successors(for: .remember).map(\.seen) == [false])
        #expect(try root.successors(for: .inspect).map(\.seen) == [false])
        #expect(try root.violatedInvariants(checking: [.distinctBindings], atLevel: 1).isEmpty)
    }
}
