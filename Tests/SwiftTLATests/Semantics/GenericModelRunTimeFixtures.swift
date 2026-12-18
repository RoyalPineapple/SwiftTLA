import SwiftTLA
import SwiftTLAMacros

/// The nodes reachable from seeds, over numbered nodes: the algorithm of the former engine model
/// `ReachableClosure`, kept here as the array baseline of the generic-model run-time benchmark.
///
/// Nodes are numbered from one, and `reached[n - 1]` tells whether node `n` is reached. The edges that leave
/// node `n` are `targets[offsets[n - 1]..<offsets[n]]`. `admit` reads one seed at each step and visits it if
/// it is new. `scan` then reads one edge of the node at `queue[head]` at each step, where `edge` counts the
/// edges of that node already read, and visits a new target. When the node has no edge left, `scan` moves
/// to the next node in the queue.
@Fair
@TLAModel
struct NumberedClosure {
    let count: Int
    let offsets: [Int]
    let targets: [Int]
    let seeds: [Int]

    private(set) var reached: [Bool]
    private(set) var queue: [Int] = []
    private(set) var admitted = 0
    private(set) var head = 0
    private(set) var edge = 0

    init(count: Int, offsets: [Int], targets: [Int], seeds: [Int]) {
        self.count = count
        self.offsets = offsets
        self.targets = targets
        self.seeds = seeds
        reached = Array(repeating: false, count: count)
    }

    @Process("NumberedClosure", label: "NumberedClosure")
    private static func run() async throws {
        while try await admit() {}
        while try await scan() {}
        try await finish()
    }

    @Step private mutating func admit() -> Bool {
        if admitted < seeds.count {
            let seed = seeds[admitted]
            admitted += 1
            if !reached[seed - 1] {
                reached[seed - 1] = true
                queue.append(seed)
            }
            return true
        } else {
            return false
        }
    }

    @Step private mutating func scan() -> Bool {
        if head < queue.count {
            let node = queue[head]
            if edge < offsets[node] - offsets[node - 1] {
                let target = targets[offsets[node - 1] + edge]
                if !reached[target - 1] {
                    reached[target - 1] = true
                    queue.append(target)
                }
                edge += 1
            } else {
                head += 1
                edge = 0
            }
            return true
        } else {
            return false
        }
    }

    @Step private func finish() {}
}

/// The same algorithm over keys: a set of reached keys and a dictionary from each key to its successors.
/// Each step matches the step of the same name in `NumberedClosure`.
@Fair
@TLAModel
struct KeyedClosure<Key: TLAKey> {
    let successors: [Key: [Key]]
    let seeds: [Key]

    private(set) var reached: Set<Key> = []
    private(set) var queue: [Key] = []
    private(set) var admitted = 0
    private(set) var head = 0
    private(set) var edge = 0

    @Process("KeyedClosure", label: "KeyedClosure")
    private static func run() async throws {
        while try await admit() {}
        while try await scan() {}
        try await finish()
    }

    @Step private mutating func admit() -> Bool {
        if admitted < seeds.count {
            let seed = seeds[admitted]
            admitted += 1
            if !reached.contains(seed) {
                reached.insert(seed)
                queue.append(seed)
            }
            return true
        } else {
            return false
        }
    }

    @Step private mutating func scan() -> Bool {
        if head < queue.count {
            let next = successors[queue[head]]!
            if edge < next.count {
                if !reached.contains(next[edge]) {
                    reached.insert(next[edge])
                    queue.append(next[edge])
                }
                edge += 1
            } else {
                head += 1
                edge = 0
            }
            return true
        } else {
            return false
        }
    }

    @Step private func finish() {}
}
