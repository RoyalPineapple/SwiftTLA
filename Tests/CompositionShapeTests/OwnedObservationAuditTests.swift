@_spi(Checking) @testable import SwiftTLA
import Testing

struct OwnedObservationAuditTests {
    @Test func observationsIncludeAnIdleNestedHolder() throws {
        var machine = try _CheckedSubject<LampRoom>(configuredWith: .init())
        let shelf = try _CheckedSubject<LampShelf>(configuredWith: .init())
        #expect(try shelf.isIdle)
        #expect(try machine._systemModel().shelf.isIdle)
        try machine.step(.flip)
        #expect(try machine._systemModel().shelf.lamp.on)
        #expect(try machine._systemModel().shelf.isIdle)
    }
}

extension OwnedObservationAuditTests {
    @Test func aSilentTurnPreventsIdleButDoesNotHoldAnInput() throws {
        var model = MixedHolder()
        model.start(moving: false)
        let machine = try _CheckedSubject<MixedHolder>(configuredWith: .init())._systemStored(model)
        #expect(try !machine.isIdle)
        #expect(try !machine._systemModel().isIdle)
        #expect(try machine.isEnabled(.cancel))
    }

    @Test func aPendingSiblingDoesNotChangeTheShelfsObservation() throws {
        var machine = try _CheckedSubject<NestedFamilyRoom>(configuredWith: .init())
        let start = try machine._systemModel()
        #expect(!start.isIdle && !start.shelf.isIdle)
        try machine.step(._inside_shelf(._inside_family(.record(process: false))))
        try machine.step(._inside_shelf(._inside_family(.record(process: true))))
        let waiting = try machine._systemModel()
        #expect(!waiting.isIdle && waiting.shelf.isIdle)
        try machine.step(._inside_sibling(.finish))
        let done = try machine._systemModel()
        #expect(done.isIdle && done.shelf.isIdle)
    }
}
