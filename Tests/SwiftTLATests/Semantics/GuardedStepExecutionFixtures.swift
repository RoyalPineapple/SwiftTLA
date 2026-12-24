import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct GuardedAlgorithm {
    private(set) var ready: Int = #anyOf(0...1)
    private(set) var value = 0

    @TLAName("guardedAlgorithm") @Process
    private static func run() async throws {
        try await choose()
        try await finish()
    }

    @Step private mutating func choose() throws {
        try #when(ready == 1)
        let quotient = 1 / ready
        let choice = try #oneOf(1...2)
        value = quotient * choice
    }

    @Step private func finish() {}
}

@TLAModel
struct GuardedProcesses {
    enum Node: String, CaseIterable, Sendable { case first, second }

    private(set) var entryReady: Int = #anyOf(0...1)
    private(set) var bodyReady: Int = #anyOf(0...1)
    private(set) var value = 0
    var nodes: Set<Node> { Set(Node.allCases) }

    @TLAName("guardedProcesses") @Process
    private static func run(@In(\Self.nodes) node: Node) async throws {
        try await enter(node)
        try await choose(1)
        try await finish(node)
    }

    @Step private mutating func enter(_ node: Node) throws {
        try #when(entryReady == 1)
        let quotient = 1 / entryReady
        let choice = try #oneOf(0...1)
        try #when(quotient * choice == 1)
        value = quotient * choice
    }

    private mutating func choose(_ divisor: Int) async throws {
        while await prepare(divisor) {}
        try await body(divisor)
    }

    @Step private mutating func prepare(_ divisor: Int) -> Bool {
        if divisor > 0 && bodyReady == 1 && value == 1 {
            assert(divisor > 0 && value == 1)
            value = 3
            return true
        } else {
            return false
        }
    }

    @Step private mutating func body(_ divisor: Int) throws {
        try #when(divisor > 0 && bodyReady == 1)
        let quotient = 1 / divisor
        let choice = try #oneOf(0...2)
        try #when(quotient * choice > 0)
        value = quotient * choice
    }

    @Step private func finish(_ node: Node) {}
}

@TLAModel
struct CheckedGuardOverflow {
    private(set) var count: Int = #anyOf(Set([1, 9_223_372_036_854_775_807]))

    @TLAName("algorithm") @Process
    private static func run() async throws { try await advance() }

    @Step private mutating func advance() throws {
        try #when(count + 1 > 0)
        count = 0
    }
}

@TLAModel
struct PrioritizedStep {
    private(set) var input: Int = #anyOf(0...3)
    private(set) var value = 0

    @Action mutating func select() throws {
        try #when(input != 3)
        if input == 0 {
            value = 10
        } else if 6 / input >= 3 {
            value = 20
        } else if input <= 2 {
            value = 30
        } else {
            value = 40
        }
    }
}
