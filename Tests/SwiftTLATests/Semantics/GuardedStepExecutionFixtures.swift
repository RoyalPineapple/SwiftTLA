import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct GuardedAlgorithm {
    var ready: Int = oneOf(0...1)
    var value = 0

    @Process("guardedAlgorithm")
    mutating func run() async {
        await choose()
        await finish()
    }

    mutating func choose() {
        require(ready == 1)
        let quotient = 1 / ready
        let choice = oneOf(1...2)
        value = quotient * choice
    }

    func finish() {}
}

@TLAModel
struct GuardedProcesses {
    enum Node: String, CaseIterable, Sendable { case first, second }

    var entryReady: Int = oneOf(0...1)
    var bodyReady: Int = oneOf(0...1)
    var value = 0
    var nodes: Set<Node> { Set(Node.allCases) }

    @Process("guardedProcesses")
    mutating func run(@In(\Self.nodes) node: Node) async {
        await enter(node)
        await finish(node)
    }

    mutating func enter(_ node: Node) async {
        require(entryReady == 1)
        let quotient = 1 / entryReady
        let choice = oneOf(0...1)
        value = quotient * choice
        require(value == 1)
        await choose(bodyReady)
    }

    @Procedure
    mutating func choose(_ divisor: Int) async {
        while await prepare(divisor) {}
        await body(divisor)
    }

    mutating func prepare(_ divisor: Int) -> Bool {
        if divisor > 0 && value == 1 {
            assert(divisor > 0 && value == 1)
            value = 3
            return true
        } else {
            return false
        }
    }

    mutating func body(_ divisor: Int) {
        require(divisor > 0)
        let quotient = 1 / divisor
        let choice = oneOf(0...2)
        value = quotient * choice
        require(value > 0)
    }

    func finish(_ node: Node) {}
}

@TLAModel
struct CheckedGuardOverflow {
    var count: Int = oneOf(Set([1, 9_223_372_036_854_775_807]))

    @Process("algorithm")
    mutating func run() async { await advance() }

    mutating func advance() {
        require(count + 1 > 0)
        count = 0
    }
}

@TLAModel
struct PrioritizedStep {
    var input: Int = oneOf(0...3)
    var value = 0

    @Action("select") mutating func select() {
        if input == 0 {
            value = 10
        } else if 6 / input >= 3 {
            value = 20
        } else if input <= 2 {
            value = 30
        } else {
            value = 40
        }
        require(value != 40)
    }
}
