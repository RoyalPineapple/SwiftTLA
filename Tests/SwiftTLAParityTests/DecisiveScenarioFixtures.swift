import Foundation
import SwiftTLA
import SwiftTLAMacros
import UpstreamParity

@TLAModel
struct TraceReplayCounter {
    private(set) var x = 0

    @Action mutating func Next() { x += 1 } // swiftlint:disable:this identifier_name
    @TLAName("BelowThree") @Invariant var belowThree: Bool { x < 3 }

    static func scenarios() -> [Machine.ValidationScenario] {
        [.run("infinite", label: "Infinite", checking: [], expectingViolations: [.BelowThree])]
    }
}

@TLAModel
struct TraceReplayInitialFailure {
    private(set) var x = 3

    @Action mutating func Next() { x += 1 } // swiftlint:disable:this identifier_name
    @TLAName("BelowThree") @Invariant var belowThree: Bool { x < 3 }

    static func scenarios() -> [Machine.ValidationScenario] {
        [
            .run("initialFailure", label: "Initial failure", checking: [], expectingViolations: [.BelowThree]),
            .run("sampledFailure", checking: [], expectingViolations: [.BelowThree], deadlock: nil,
                 checkingMode: .simulation(traces: 2, maximumDepth: 3)),
            .run("sampledUnchecked", checking: [], deadlock: nil, checkingMode: .simulation(traces: 2, maximumDepth: 3))
        ]
    }
}

@TLAModel
struct TraceReplaySampledConstraints {
    let includeBoundary: Bool
    private(set) var x = 0

    @Action mutating func advance() throws {
        try require(x < 4)
        x += 1
    }

    @Action mutating func jump() throws {
        try require(x == 0)
        x = 2
    }

    @Constraint var admitted: Bool { includeBoundary || x < 3 }
    @ActionConstraint(on: \Self.x)
    func increments(_ before: Int, _ after: Int) -> Bool { after == before + 1 }
    @TLAName("BelowThree") @Invariant var belowThree: Bool { x < 3 }
}

@TLAModel
struct TraceReplayDeadlock {
    private(set) var x = 0

    @Action mutating func Next() throws { // swiftlint:disable:this identifier_name
        try require(x < 0)
        x += 1
    }

    static func scenarios() -> [Machine.ValidationScenario] {
        [.run("deadlock", label: "Deadlock", checking: [], deadlock: .violated)]
    }
}

@TLAModel
struct TraceReplayQueries {
    private(set) var x = 0

    @Action mutating func Next() { x += 1 } // swiftlint:disable:this identifier_name
    @TLAName("BelowThree") @Invariant var belowThree: Bool { x < 3 }
    @TLAName("Started") @Reachable var started: Bool { x == 0 }
    @TLAName("ReachedTwo") @Reachable var reachedTwo: Bool { x == 2 }
    @TLAName("Later") @Reachable var later: Bool { x == 4 }

    static func scenarios() -> [Machine.ValidationScenario] {
        [.run("mixedQueries", label: "Mixed queries", checking: [.Started, .ReachedTwo, .Later], expectingViolations: [.BelowThree])]
    }
}

func decisiveTraceData() throws -> Data {
    try Data(contentsOf: URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/FiniteGraph/TLCTrace/violation-counterexample.json"))
}
