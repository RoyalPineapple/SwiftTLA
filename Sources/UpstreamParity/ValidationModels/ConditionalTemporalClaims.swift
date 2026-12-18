import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ConditionalTemporalClaims {
    enum Location: String, CaseIterable { case converge; case done = "Done" }

    private(set) package var value: Int = anyOf(0...1)
    @Control private(set) var pc: Location = .converge

    @Fair @Action("converge") mutating func converge() throws {
        try require(pc == .converge)
        value = 2
    }

    @Action("Terminating") mutating func terminating() throws {
        try require(pc == .done)
    }

    @Temporal("startsHere") var startsHere: TemporalProperty {
        .conditional(value == 0,
            then: .all([.eventually(value == 0), .eventuallyAlways(value == 2), .leadsTo(value == 0, value == 2)]),
            else: .conditional(value == 1, then: .eventually(value == 1), else: .always(false)))
    }

    @Temporal("missesOtherInitial") var missesOtherInitial: TemporalProperty {
        .conditional(value == 0, then: .eventually(value == 1), else: .eventually(value == 2))
    }

    package static func scenarios() -> [Machine.ValidationScenario] {
        [.run("mergedPaths", label: "Merged paths", checking: [.startsHere], expectingViolations: [.missesOtherInitial])]
    }
}
