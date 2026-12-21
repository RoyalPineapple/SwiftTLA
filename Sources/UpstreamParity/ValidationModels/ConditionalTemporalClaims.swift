import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ConditionalTemporalClaims {
    package enum Location: String, CaseIterable { case converge; case done = "Done" }

    private(set) package var value: Int = #anyOf(0...1)
    private(set) var pc: Location = .converge

    @Fair @Action mutating func converge() throws {
        try #when(pc == .converge)
        value = 2
    }

    @TLAName("Terminating") @Action mutating func terminating() throws {
        try #when(pc == .done)
    }

    @Temporal var startsHere: TemporalProperty {
        .conditional(value == 0,
            then: .eventually(value == 0),
            else: .conditional(value == 1, then: .eventually(value == 1), else: .always(false)))
    }

    @Temporal var settlesAfterZero: TemporalProperty {
        .conditional(value == 0, then: .eventuallyAlways(value == 2), else: .always(true))
    }

    @Temporal var convergesFromZero: TemporalProperty {
        .conditional(value == 0, then: .leadsTo(value == 0, value == 2), else: .always(true))
    }

    @Temporal var missesOtherInitial: TemporalProperty {
        .conditional(value == 0, then: .eventually(value == 1), else: .eventually(value == 2))
    }
}

extension ConditionalTemporalClaims {
    package static func scenarios() -> [CheckRequest<Machine>] {
        [.init("mergedPaths", label: "Merged paths", checking: [.startsHere, .settlesAfterZero, .convergesFromZero],
               expectingViolations: [.missesOtherInitial])]
    }
}
