import Foundation
import GeneratedMachineDocumentation
import SwiftTLA
import Testing

struct PreferredLevelStartTests {
    @Test("Public memberwise construction, preferred start, and selected legal starts retain their own values")
    func storedAndPreferredDefaults() throws {
        typealias Model = PreferredLevelStart
        let level: WritableKeyPath<Model.State, Int> = \Model.State.level
        let stored = Model.State(level: 1, enabled: true)
        #expect(Model.State(level: 1) == Model.initial)
        let preferredState = Model.initial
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
}
