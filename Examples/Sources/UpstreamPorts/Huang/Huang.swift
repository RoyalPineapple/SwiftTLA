// Huang's termination detection: the leader hands out weight with every message it sends, every process
// returns its weight when it goes idle, and the leader knows the computation is over once it holds all of it.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/Huang/Huang.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("Huang") @TLAModel
package struct HuangModel {
    package enum Process: CaseIterable {
        @TLAName("L") case leader
        @TLAName("P1") case p1
        @TLAName("P2") case p2
        @TLAName("P3") case p3
        @TLAName("P4") case p4
    }

    /// A dyadic rational `num / den`, kept in lowest terms as the community module `DyadicRationals` keeps it.
    package struct Weight: Hashable, Sendable {
        package let num: Int
        package let den: Int
    }

    @TLAName("Procs") package let processes: Set<Process>
    @TLAName("Leader") package let leader: Process

    private(set) package var active: TotalMap<Process, Bool>
    private(set) package var weight: TotalMap<Process, Weight>
    @TLAName("msgs") private(set) package var messages: TotalMap<Process, [Weight]>

    init(processes: Set<Process>, leader: Process) {
        self.processes = processes
        self.leader = leader
        active = TotalMap(keys: processes) { process in process == leader }
        weight = TotalMap(keys: processes) { process in process == leader ? Self.one : Self.zero }
        messages = TotalMap(keys: processes, repeating: [])
    }

    @Assumption var leaderIsAProcess: Bool { processes.contains(leader) }

    var workers: Set<Process> { processes.subtracting([leader]) }

    // MARK: Dyadic rationals

    static let zero = Weight(num: 0, den: 1)
    static let one = Weight(num: 1, den: 1)

    static func reduced(_ value: Weight) -> Weight {
        let common = Set((1...value.den).filter { d in value.num % d == 0 && value.den % d == 0 })
        let divisor = #choose(from: common) { d in common.allSatisfy { other in other <= d } }
        return divisor == 1 ? value : Weight(num: value.num / divisor, den: value.den / divisor)
    }

    /// Both denominators are powers of two, so the larger one is a common denominator.
    static func add(_ left: Weight, _ right: Weight) -> Weight {
        let den = left.den > right.den ? left.den : right.den
        return left == zero ? right : reduced(Weight(num: left.num * (den / left.den) + right.num * (den / right.den), den: den))
    }

    static func half(_ value: Weight) -> Weight { reduced(Weight(num: value.num, den: value.den * 2)) }

    static func powerOfTwo(_ exponent: Int) -> Int { exponent == 0 ? 1 : 2 * powerOfTwo(exponent - 1) }

    static func isDyadic(_ value: Weight) -> Bool { (0...value.den).contains { i in powerOfTwo(i) == value.den } }

    static func sum(_ values: [Weight], from index: Int) -> Weight {
        index == values.count ? zero : add(values[index], sum(values, from: index + 1))
    }

    /// `Sum(msgs, Procs)`: every message in transit, one process at a time.
    func weightInTransit() -> Weight {
        func total(_ remaining: Set<Process>) -> Weight {
            guard !remaining.isEmpty else { return Self.zero }
            let process = #choose(from: remaining) { _ in true }
            return Self.add(Self.sum(messages[process], from: 0), total(remaining.subtracting([process])))
        }
        return total(processes)
    }

    /// The weight the processes hold, one process at a time.
    func weightHeld() -> Weight {
        func total(_ remaining: Set<Process>) -> Weight {
            guard !remaining.isEmpty else { return Self.zero }
            let process = #choose(from: remaining) { _ in true }
            return Self.add(weight[process], total(remaining.subtracting([process])))
        }
        return total(processes)
    }

    // MARK: Steps

    /// An active process sends a message to any process, with half of its weight.
    @TLAName("SendMsg") @Action
    mutating func send(@In(\Self.processes) sender: Process) throws {
        try #when(active[sender])
        let receiver = try #oneOf(processes)
        weight[sender] = Self.half(weight[sender])
        messages[receiver].append(weight[sender])
    }

    /// A worker takes any message waiting for it, in any order, and becomes active.
    @Fair(.each) @TLAName("RcvMsg") @Action
    mutating func receive(@In(\Self.workers) process: Process) throws {
        let index = try #oneOf(0..<messages[process].count)
        let received = messages[process][index]
        active[process] = true
        weight[process] = Self.add(weight[process], received)
        messages[process].remove(at: index)
    }

    /// An active worker goes idle and sends its whole weight back to the leader.
    @Fair(.each) @TLAName("Idle") @Action
    mutating func idle(@In(\Self.workers) process: Process) throws {
        try #when(active[process])
        active[process] = false
        messages[leader].append(weight[process])
        weight[process] = Self.zero
    }

    @Fair @TLAName("IdleLdr") @Action
    mutating func leaderIdle() throws {
        try #when(active[leader])
        active[leader] = false
    }

    /// The leader takes back weight from any message waiting for it, without becoming active.
    @Fair @TLAName("RcvLdr") @Action
    mutating func leaderReceive() throws {
        let index = try #oneOf(0..<messages[leader].count)
        let received = messages[leader][index]
        weight[leader] = Self.add(weight[leader], received)
        messages[leader].remove(at: index)
    }

    // MARK: Claims

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        processes.allSatisfy { process in messages[process].allSatisfy { value in Self.isDyadic(value) } && Self.isDyadic(weight[process]) }
            && Self.add(weightHeld(), weightInTransit()) == Self.one
    }

    var terminationDetected: Bool { !active[leader] && weight[leader] == Self.one }

    var terminated: Bool { processes.allSatisfy { process in !active[process] && messages[process].isEmpty } }

    /// `[](TerminationDetected => []Terminated)`. No step leaves a terminated state, since every step needs an
    /// active process or a waiting message, so `[]Terminated` holds wherever `Terminated` does.
    @TLAName("Safe") @Temporal var safe: TemporalProperty { .always(!terminationDetected || terminated) }

    @TLAName("Live") @LeadsTo(from: \Self.terminated) var live: Bool { terminationDetected }

    /// Weights halve without end; the published model stops expanding a state once any denominator passes 8.
    @TLAName("StateConstraint") @Constraint var boundedWeights: Bool { processes.allSatisfy { process in weight[process].den <= 8 } }
}
