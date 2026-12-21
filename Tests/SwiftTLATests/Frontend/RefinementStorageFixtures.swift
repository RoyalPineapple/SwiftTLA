import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ReadingTarget {
    private(set) var value = 2

    @Process private static func run() async throws {
        let saved = try await read()
        try await write(saved)
    }

    @Step private func read() -> Int { value }
    @Step private mutating func write(_ n: Int) { value = n + 1 }
}

@TLAModel
struct ReadingSource {
    private(set) var value = 2

    @Process private static func run() async throws {
        let saved = try await read()
        try await write(saved)
    }

    @Step private func read() -> Int { value }
    @Step private mutating func write(_ n: Int) { value = n + 1 }

    @Refinement var simpler: ReadingTarget { ReadingTarget(value: value) }
}

@Outputs enum ProjectionEvent: Hashable, Sendable { case lit }

@TLAModel(outputs: ProjectionEvent.self)
struct LightTarget {
    private(set) var on = false

    @Action mutating func light() throws {
        try #when(!on)
        on = true
        outputs.lit()
    }
}

@TLAModel(outputs: ProjectionEvent.self)
struct LightSource {
    private(set) var uses = 0

    @Action mutating func light() throws {
        try #when(uses == 0)
        uses += 1
        outputs.lit()
    }

    @Refinement var simple: LightTarget { LightTarget(on: uses > 0) }
}

@TLAModel(refinementTarget: true)
struct WaitingTarget {
    private(set) var value = 0

    @Process private static func run(@In(1...2) id: Int) async throws {
        while true {
            try await enter(id)
            try await leave(id)
        }
    }

    @TLAName("start") @Step private mutating func enter(_ id: Int) { value += 1 }
    @TLAName("end") @Step private mutating func leave(_ id: Int) { value -= 1 }
}

@TLAModel
struct WaitingSource {
    private(set) var value = 0
    private(set) var labels: TotalMap<Int, String> = TotalMap(keys: 1...2, repeating: "start")

    @Action mutating func enter(@In(1...2) id: Int) throws {
        try #when(labels[id] == "start")
        labels[id] = "end"
        value += 1
    }

    @Action mutating func leave(@In(1...2) id: Int) throws {
        try #when(labels[id] == "end")
        labels[id] = "start"
        value -= 1
    }

    @Refinement(behavior: .initialAndNext) var simpler: WaitingTarget {
        WaitingTarget(value: value, position: SwiftTLA.formalProjection(labels))
    }
}

@TLAModel(refinementTarget: true)
struct FinishingTarget {
    private(set) var count = 0

    @Process private static func run(@In(1...2) id: Int) async throws {
        try await finish(id)
    }

    @Step private mutating func finish(_ id: Int) { count += 1 }
}

@TLAModel
struct CopyTarget {
    private(set) var value = 0

    @Process private static func run() async throws {
        try await begin()
        try await copy(7)
        try await finish()
    }

    @Step private mutating func begin() { value = 1 }
    private mutating func copy(_ input: Int) async { await write(input) }
    @Step private mutating func write(_ input: Int) { value = input }
    @Step private mutating func finish() { value += 1 }
}

@TLAModel
struct CopySource {
    private(set) var value = 0

    @Process private static func run() async throws {
        try await begin()
        try await copy(7)
        try await finish()
    }

    @Step private mutating func begin() { value = 1 }
    private mutating func copy(_ input: Int) async { await write(input) }
    @Step private mutating func write(_ input: Int) { value = input }
    @Step private mutating func finish() { value += 1 }

    @Refinement var simpler: CopyTarget { CopyTarget(value: value) }
}

@TLAModel
struct FinishingPeer {
    private(set) var count = 0

    @Process private static func run(@In(1...2) id: Int) async throws {
        try await finish(id)
    }

    @Step private mutating func finish(_ id: Int) { count += 1 }

    @Refinement var simpler: FinishingTarget { FinishingTarget(count: count) }
}

@TLAModel(refinementTarget: true)
struct FinalLabelTarget {
    private(set) var count = 0

    @Process private static func run(@In(1...2) id: Int) async throws {
        try await finish(id)
    }

    @TLAName("finished") @Step private mutating func finish(_ id: Int) { count += 1 }
}

@TLAModel
struct LoopingSwitch {
    private(set) var on = false

    @Process private static func run() async throws {
        while true { try await flip() }
    }

    @Step private mutating func flip() { on = !on }
}
