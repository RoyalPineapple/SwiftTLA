import SwiftTLA
import SwiftTLAMacros

/// Branching bisimulation on a finite labelled transition system whose silent steps form no cycle. With no silent
/// step it is strong bisimulation. The adapter interns each complete interaction (including its ordered batch) and
/// each vector of observations. Unlike value numbering this graph may have cycles.
///
/// A member of a linked model can take steps of its own that its parent never sees: a step that sends nothing and
/// changes nothing the parent observes. Two states may differ only in whether such a step has happened yet. Strong
/// bisimulation keeps them apart, because one has a step the other lacks. Branching bisimulation lets a silent step
/// stay inside its class, so they can share one.
///
/// A silent step is inert when it moves to another state of the same class. A silent step to the same state is not:
/// it can repeat forever, and a state that can do that must stay apart from one that stops. Each state's signature is every step
/// that leaves it or any state it reaches by inert steps: the label and the class reached. An inert step adds
/// nothing of its own. A silent step that leaves its class keeps its own label, so a run can take the same step from
/// any state of the class. Two states in one class with equal signatures stay together. Each round reads only the last completed partition, so the classes
/// only split, and the first round in which none splits is stable.
///
/// The caller orders the states so that every silent step's target comes before its source: `order`. A silent step
/// that stays where it is needs no place in the order, since it is never inert. A longer silent cycle has no such order:
/// the caller then marks no step silent, which is strong bisimulation.
/// `saturate` visits the states in that order and collects each one's signature from those it reaches by inert
/// steps, already collected. `classify` then names each state's new class by the first state with the same old class
/// and signature, in state order. Blocks are named by their first concrete state in discovery order.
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
    package let silent: [Bool]
    package let order: [Int]
    /// Each state's position in `order`.
    package let rank: [Int]
    private(set) package var blocks: [Int]
    private(set) package var reach: [Int: Set<Continuation>] = [:]
    private(set) package var position: Int = 0
    private(set) package var next: [Int] = []
    private(set) package var representatives: [Signature: Int] = [:]
    package enum Location: String, CaseIterable, Sendable {
        case saturate, classify, finishRound, done
    }
    private(set) package var pc: Location = .saturate

    init(observations: [Int], offsets: [Int], labels: [Int], targets: [Int], silent: [Bool], order: [Int], rank: [Int]) {
        self.observations = observations
        self.offsets = offsets
        self.labels = labels
        self.targets = targets
        self.silent = silent
        self.order = order
        self.rank = rank
        blocks = observations
    }

    /// Every silent step's target comes before its source in `order`, which lists each state once.
    @Assumption var validGraph: Bool {
        observations.count > 0 && offsets.count == observations.count + 1
            && offsets[0] == 0 && offsets[observations.count] == targets.count && labels.count == targets.count
            && silent.count == targets.count && order.count == observations.count && rank.count == observations.count
            && (0..<observations.count).allSatisfy { i in
                order[i] >= 0 && order[i] < observations.count && rank[order[i]] == i
            }
            && (0..<observations.count).allSatisfy { i in
                observations[i] >= 0 && observations[i] < observations.count && offsets[i] <= offsets[i + 1]
            }
            && (0..<targets.count).allSatisfy { i in
                labels[i] >= 0 && labels[i] < targets.count && targets[i] >= 0 && targets[i] < observations.count
            }
            && (0..<observations.count).allSatisfy { state in
                (offsets[state]..<offsets[state + 1]).allSatisfy { edge in
                    !silent[edge] || targets[edge] == state || rank[targets[edge]] < rank[state]
                }
            }
    }

    /// A silent step that stays where it is can repeat forever: it is a step of its own, so a state that can spin
    /// silently is never joined with one that stops.
    func inert(_ edge: Int, from state: Int) -> Bool {
        silent[edge] && targets[edge] != state && blocks[targets[edge]] == blocks[state]
    }

    /// The steps that leave `state` itself, apart from its inert ones.
    func direct(_ state: Int) -> Set<Continuation> {
        Set((offsets[state]..<offsets[state + 1]).filter { edge in !inert(edge, from: state) }.map { edge in
            Continuation(label: labels[edge], block: blocks[targets[edge]])
        })
    }

    /// The steps that leave `state` or a state it reaches by inert steps, from what `saturate` has collected.
    func signature(_ state: Int) -> Set<Continuation> {
        (offsets[state]..<offsets[state + 1]).filter { edge in inert(edge, from: state) }
            .reduce(direct(state)) { found, edge in found.union(reach[targets[edge], default: []]) }
    }

    @Action mutating func saturate() throws {
        try #when(pc == .saturate)
        let state = order[position]
        reach[state] = signature(state)
        position += 1
        if position == order.count { pc = .classify }
    }

    @Action mutating func classify() throws {
        try #when(pc == .classify)
        let state = next.count
        let key = Signature(block: blocks[state], successors: reach[state, default: []])
        let first = representatives[key, default: state]
        if first == state {
            representatives.updateValue(state, forKey: key)
        }
        next.append(first)
        if next.count == blocks.count { pc = .finishRound }
    }

    @Action mutating func finishRound() throws {
        try #when(pc == .finishRound)
        if blocks == next {
            // The signatures stay: they were collected from these classes, which `stable` checks against.
            pc = .done
        } else {
            pc = .saturate
            reach = [:]
        }
        blocks = next
        next = []
        representatives = [:]
        position = 0
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws {
        try #when(pc == .done)
    }

    @Invariant var phaseMatchesRows: Bool {
        (pc != .saturate || (next.isEmpty && position < order.count))
            && (pc != .classify || (next.count < blocks.count && position == order.count))
            && (pc != .finishRound || next.count == blocks.count)
            && (pc != .done || (next.isEmpty && representatives.keys.count == 0))
    }

    /// The classes are final: every state observes as its class's first state does, and can take the same steps to the
    /// same classes, after silent steps inside its class.
    @Invariant var stable: Bool {
        pc != .done || (0..<blocks.count).allSatisfy { i in
            observations[i] == observations[blocks[i]] && reach[i, default: []] == signature(i)
                && reach[i, default: []] == reach[blocks[i], default: []]
        }
    }

    /// Every state collected so far has its signature from the current classes.
    @Invariant var collected: Bool {
        pc != .saturate || (0..<position).allSatisfy { index in
            reach[order[index], default: []] == signature(order[index])
        }
    }

    @Temporal var terminates: TemporalProperty { .eventually(pc == .done) }
}

extension LinkedPartition.State {
    package var done: Bool { pc == .done }
}

extension LinkedPartition.Configuration {
    /// Strong bisimulation: no step is silent.
    package init(observations: [Int], offsets: [Int], labels: [Int], targets: [Int]) {
        self.init(observations: observations, offsets: offsets, labels: labels, targets: targets,
                  silent: targets.map { _ in false }, order: Array(observations.indices), rank: Array(observations.indices))
    }

    /// At most one naming round, N-1 strict splits and one stable round, each visiting every state twice.
    package var stepBound: Int { (observations.count + 1) * (2 * observations.count + 1) }
}
