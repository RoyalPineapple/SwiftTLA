import SwiftTLA
import SwiftTLAMacros

@TLAModel
public struct Leaf {
    @Outputs public enum Output: Hashable, Sendable {
        case first
        case second
    }

    public private(set) var phase = 0

    public init() {}

    @Action mutating func start() throws {
        try #when(phase == 0)
        phase = 1
    }

    @Process private static func run() async throws {
        while true { try await finish() }
    }

    @Step private mutating func finish() throws {
        try #when(phase == 1)
        phase = 2
        outputs.first()
        outputs.second()
    }

    @Action mutating func reset() throws {
        try #when(phase == 2)
        phase = 0
    }
}

@TLAModel
public struct Middle {
    @Outputs public enum Output: Hashable, Sendable {
        case first
        case second
    }

    @Owned public private(set) var leaf = Leaf()
    public private(set) var code = 0

    public init() {}

    @Action mutating func start() throws { try leaf.start() }

    @Action mutating func reset() throws {
        try leaf.reset()
        code = 0
    }

    @Outputs(of: \Self.leaf)
    private mutating func leafSaid(_ output: Leaf.Output) {
        switch output {
        case .first:
            code = 10 * code + 1
            outputs.first()
        case .second:
            code = 10 * code + 2
            outputs.second()
        }
    }
}

@TLAModel
public struct Outer {
    @Outputs public enum Output: Hashable, Sendable {
        case first
        case second
    }

    @Owned public private(set) var middle = Middle()
    public private(set) var code = 0

    public init() {}

    @Action mutating func start() throws { try middle.start() }

    @Action mutating func reset() throws {
        try middle.reset()
        code = 0
    }

    @Outputs(of: \Self.middle)
    private mutating func middleSaid(_ output: Middle.Output) {
        switch output {
        case .first:
            code = 10 * code + 1
            outputs.first()
        case .second:
            code = 10 * code + 2
            outputs.second()
        }
    }

    @Invariant var exact: Bool {
        (middle.leaf.phase == 0 || middle.leaf.phase == 1 || middle.leaf.phase == 2)
            && middle.code == (middle.leaf.phase == 2 ? 12 : 0)
            && code == middle.code
    }

    @Reachable var finished: Bool { middle.leaf.phase == 2 }

    @Temporal var completion: TemporalProperty {
        .leadsTo(middle.leaf.phase == 1, middle.leaf.phase == 2)
    }

    @Temporal var resolution: TemporalProperty {
        .leadsTo(middle.leaf.phase == 1, middle.leaf.phase != 1)
    }
}
