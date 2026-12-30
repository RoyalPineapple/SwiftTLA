import SwiftTLA
import SwiftTLAMacros

/// Strong bisimulation on a finite labelled transition system. The adapter interns each
/// complete interaction (including its ordered batch) and each vector of observations.
/// Unlike value numbering this graph may have cycles. Each round reads only the last
/// completed partition. Blocks are named by their first concrete state in discovery order.
@Fair
@TLAModel
package struct LinkedPartition {
    package struct Continuation: Hashable, Sendable, FormalCollectionElement {
        package let label: Int
        package let block: Int
    }

    package struct Signature: Hashable, Sendable, FormalCollectionElement {
        package let block: Int
        package let successors: Set<Continuation>
    }

    package let observations: [Int]
    package let offsets: [Int]
    package let labels: [Int]
    package let targets: [Int]
    private(set) package var blocks: [Int]
    private(set) package var next: [Int] = []
    private(set) package var representatives: [Signature: Int] = [:]
    package enum Location: String, CaseIterable, Sendable {
        case classify, finishRound, done
    }
    private(set) package var pc: Location = .classify

    init(observations: [Int], offsets: [Int], labels: [Int], targets: [Int]) {
        self.observations = observations
        self.offsets = offsets
        self.labels = labels
        self.targets = targets
        blocks = observations
    }

    @Assumption var validGraph: Bool {
        let shape: Bool = observations.count > 0 && offsets.count == observations.count + 1
            && offsets[0] == 0 && offsets[observations.count] == targets.count && labels.count == targets.count
        let rows: Bool = shape && (0..<observations.count).allSatisfy { i in
            observations[i] >= 0 && observations[i] < observations.count && offsets[i] <= offsets[i + 1]
        }
        return rows && (0..<targets.count).allSatisfy { i in
            labels[i] >= 0 && labels[i] < targets.count && targets[i] >= 0 && targets[i] < observations.count
        }
    }

    func continuations(_ state: Int) -> Set<Continuation> {
        Set((offsets[state]..<offsets[state + 1]).map { edge in
            Continuation(label: labels[edge], block: blocks[targets[edge]])
        })
    }

    @Action mutating func classify() throws {
        try #when(pc == .classify)
        let state = next.count
        let signature = Signature(block: blocks[state], successors: continuations(state))
        let first = representatives[signature, default: state]
        if first == state {
            representatives.updateValue(state, forKey: signature)
        }
        next.append(first)
        if next.count == blocks.count { pc = .finishRound }
    }

    @Action mutating func finishRound() throws {
        try #when(pc == .finishRound)
        if blocks == next { pc = .done } else { pc = .classify }
        blocks = next
        next = []
        representatives = [:]
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws {
        try #when(pc == .done)
    }

    @Invariant var phaseMatchesRows: Bool {
        let classifying: Bool = pc != .classify || next.count < blocks.count
        let round: Bool = classifying && (pc != .finishRound || next.count == blocks.count)
        return round && (pc != .done || (next.isEmpty && representatives.keys.count == 0))
    }

    /// When done, two states share a block exactly when they observe the same and their moves lead to the
    /// same blocks by the same labels. One way makes the partition stable; the other way rules out a finer one,
    /// since joining two blocks whose states all look alike would still be stable.
    @Invariant var stable: Bool {
        pc != .done || (0..<blocks.count).allSatisfy { i in
            (0..<blocks.count).allSatisfy { j in
                (blocks[i] == blocks[j])
                    == (observations[i] == observations[j] && continuations(i) == continuations(j))
            }
        }
    }

    @Temporal var terminates: TemporalProperty { .eventually(pc == .done) }
}

extension LinkedPartition {
    package var done: Bool { pc == .done }
}

extension LinkedPartition.Configuration {
    /// At most one naming round, N-1 strict splits and one stable round.
    package var stepBound: Int { (observations.count + 2) * (observations.count + 1) }
}
