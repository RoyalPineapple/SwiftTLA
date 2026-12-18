import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct GuardedAlgorithm {
    var ready: Int = anyOf(0...1)
    var value = 0

    @Process("guardedAlgorithm")
    static func run() async throws {
        try await choose()
        try await finish()
    }

    mutating func choose() throws {
        try require(ready == 1)
        let quotient = 1 / ready
        let choice = try oneOf(1...2)
        value = quotient * choice
    }

    func finish() {}
}

@TLAModel
struct GuardedProcesses {
    enum Node: String, CaseIterable, Sendable { case first, second }

    var entryReady: Int = anyOf(0...1)
    var bodyReady: Int = anyOf(0...1)
    var value = 0
    var nodes: Set<Node> { Set(Node.allCases) }

    @Process("guardedProcesses")
    static func run(@In(\Self.nodes) node: Node) async throws {
        try await enter(node)
        try await choose(1)
        try await finish(node)
    }

    mutating func enter(_ node: Node) throws {
        try require(entryReady == 1)
        let quotient = 1 / entryReady
        let choice = try oneOf(0...1)
        value = quotient * choice
        try require(value == 1)
    }

    mutating func choose(_ divisor: Int) async throws {
        while await prepare(divisor) {}
        try await body(divisor)
    }

    mutating func prepare(_ divisor: Int) -> Bool {
        if divisor > 0 && bodyReady == 1 && value == 1 {
            assert(divisor > 0 && value == 1)
            value = 3
            return true
        } else {
            return false
        }
    }

    mutating func body(_ divisor: Int) throws {
        try require(divisor > 0 && bodyReady == 1)
        let quotient = 1 / divisor
        let choice = try oneOf(0...2)
        value = quotient * choice
        try require(value > 0)
    }

    func finish(_ node: Node) {}
}

@TLAModel
struct CheckedGuardOverflow {
    var count: Int = anyOf(Set([1, 9_223_372_036_854_775_807]))

    @Process("algorithm")
    static func run() async throws { try await advance() }

    mutating func advance() throws {
        try require(count + 1 > 0)
        count = 0
    }
}

@TLAModel
struct PrioritizedStep {
    var input: Int = anyOf(0...3)
    var value = 0

    @Action("select") mutating func select() throws {
        if input == 0 {
            value = 10
        } else if 6 / input >= 3 {
            value = 20
        } else if input <= 2 {
            value = 30
        } else {
            value = 40
        }
        try require(value != 40)
    }
}
