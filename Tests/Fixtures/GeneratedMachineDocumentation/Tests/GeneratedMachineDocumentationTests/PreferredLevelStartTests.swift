import Foundation
import GeneratedMachineDocumentation
import SwiftTLA
import Testing

struct PreferredLevelStartTests {
    @Test("Public memberwise construction, preferred start, and selected legal starts retain their own values")
    func storedAndPreferredDefaults() throws {
        typealias Model = PreferredLevelStart
        let level: KeyPath<Model, Int> = \Model.level
        let stored = Model(level: 1, enabled: true)
        let preferredState = Model.initial
        let outside = Model(level: 3, enabled: preferredState.enabled)
        #expect(stored[keyPath: level] == 1 && stored.enabled)
        #expect(preferredState == .init(level: 1, enabled: false))
        #expect(outside[keyPath: level] == 3 && !outside.enabled)
        #expect(Model.fieldIdentities[level]?.formalName == "Level")

        let starts = try Model.initialMachines()
        #expect(starts.map { $0[keyPath: level] }.sorted() == [0, 1, 2])
        #expect(starts.allSatisfy { !$0.enabled })
        let preferred = try Model(configuredWith: .init())
        #expect(preferred == preferredState)
        #expect(try Model(validating: preferredState).snapshot == preferred.snapshot)

        let formalLevel = try #require(TLAStateProjection.Token(validating: "Level"))
        let formalEnabled = try #require(TLAStateProjection.Token(validating: "enabled"))
        for start in starts {
            let selection = Model(level: start[keyPath: level], enabled: false)
            let selected = try Model(validating: selection)
            #expect(selected.snapshot == start.snapshot)
            let projection = try selected.formalProjection(of: selected.snapshot)
            #expect(projection.value(for: formalLevel) == .int(selection.level))
            #expect(projection.value(for: formalEnabled) == .bool(false))
        }
        #expect(throws: GeneratedMachineError.invalidInitialState) { try Model(validating: stored) }
        #expect(throws: GeneratedMachineError.invalidInitialState) {
            try Model(validating: outside)
        }
    }
}
