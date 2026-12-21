import Foundation
@testable import SwiftTLA
import SwiftTLACompilerSupport
import Testing

struct EnabledActionDependencyOrderTests {
    @Test("a compiled model orders its actions by ENABLED reads and closes them")
    func compiledModelOrdersAndCloses() throws {
        let spec = canonicalTestSpec(variables: [("value", .value(.int(0)))], actions: [
            ("first", .guard_(.enabledAction("second")), []),
            ("second", .guard_(.enabledAction("third")), []),
            ("third", .guard_(.value(.bool(true))), [])
        ])
        let behavior = try spec.compile().semantics.behavior
        #expect(behavior.enabledActionIndices == [2, 1, 0])
        let ids = behavior.actions.map(\.id)
        #expect(behavior.enabledActionDependencies == [ids[0]: [ids[1], ids[2]], ids[1]: [ids[2]], ids[2]: []])
    }

    @Test("a cycle names every action that cannot be ordered, in declaration order")
    func cycleNamesTheUnorderedActions() throws {
        let spec = canonicalTestSpec(variables: [("value", .value(.int(0)))], actions: [
            ("free", .guard_(.value(.bool(true))), []),
            ("waits", .guard_(.enabledAction("loopB")), []),
            ("loopA", .guard_(.enabledAction("loopB")), []),
            ("loopB", .guard_(.enabledAction("loopA")), [])
        ])
        do {
            _ = try spec.compile()
            Issue.record("Expected a cyclic ENABLED diagnostic")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .cyclicActionEnabledness)
            #expect(diagnostic.path == "actions")
            #expect(diagnostic.actual == "unresolved ENABLED dependencies among actions waits, loopA, loopB")
        }
    }
}
