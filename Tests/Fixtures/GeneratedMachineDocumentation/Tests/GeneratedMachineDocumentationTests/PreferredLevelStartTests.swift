import Foundation
import GeneratedMachineDocumentation
import SwiftTLA
import Testing

struct PreferredLevelStartTests {
    @Test("Public memberwise construction, preferred start, and selected legal starts retain their own values")
    func storedAndPreferredDefaults() throws {
        typealias Model = PreferredLevelStart
        let level: WritableKeyPath<Model, Int> = \Model.level
        let stored = Model(level: 1, enabled: true)
        #expect(Model(level: 1) == Model.initial)
        let preferredState = Model.initial
        var edited = preferredState
        edited[keyPath: level] = 3
        #expect(stored == .init(level: 1, enabled: true))
        #expect(preferredState == .init(level: 1, enabled: false))
        #expect(edited == .init(level: 3, enabled: false))
        #expect(Model.fieldIdentities[level]?.formalName == "Level")

        let starts = try Model.initialMachines()
        #expect(starts.map { $0[keyPath: level] }.sorted() == [0, 1, 2])
        #expect(starts.allSatisfy { !$0.enabled })
        let preferred = try Model.makeMachine()
        #expect(preferred == preferredState)
        #expect(try Model.makeMachine(preferredState).snapshot == preferred.snapshot)

        let formalLevel = try #require(TLAStateProjection.Token(validating: "Level"))
        let formalEnabled = try #require(TLAStateProjection.Token(validating: "enabled"))
        for start in starts {
            let selection = Model(level: start[keyPath: level], enabled: false)
            let selected = try Model.makeMachine(selection)
            #expect(selected.snapshot == start.snapshot)
            let projection = try selected.formalProjection(of: selected.snapshot)
            #expect(projection.value(for: formalLevel) == .int(selection.level))
            #expect(projection.value(for: formalEnabled) == .bool(false))
        }
        #expect(throws: GeneratedMachineError.invalidInitialState) { try Model.makeMachine(stored) }
        #expect(throws: GeneratedMachineError.invalidInitialState) {
            try Model.makeMachine(edited)
        }
    }
}
