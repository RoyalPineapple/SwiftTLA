import SwiftTLA
import SwiftTLAMacros

/// A matching of every left vertex of a bipartite graph to its own right vertex, by augmenting paths
/// (Kuhn's algorithm), or the left vertex for which none exists.
///
/// Left vertices are numbered from one through `leftCount`, right vertices from one through
/// `rightCount`. The candidates of left vertex `l` are positions `offsets[l] + 1` through
/// `offsets[l + 1]` of `targets`, read in that order. A candidate may repeat.
///
/// Output: `failed`, and `partner` and `owner`. When `failed` is false every left vertex has a partner,
/// and `partner[l]` is the right vertex matched to `l`; `owner[r]` is the left vertex matched to `r`, zero
/// for a right vertex left free. When `failed` is true, `root` is the first left vertex with no augmenting
/// path, and no matching gives every left vertex a partner (`failureIsAHallViolation`).
///
/// One round for each left vertex in number order (`nextLeft`): the round's `root` searches depth first
/// for an alternating path to a free right vertex. `scan` reads the next candidate of `current`. A right
/// vertex the round has already seen (`seen[r] == root`) is skipped. A free one is seen and ends the
/// search: `augment` then walks back along the path, gives each right vertex on it to the left vertex that
/// reached it and stops at the root. For an owned one, `descend` sees it and continues the search from its
/// owner, which remembers the left vertex it was reached from (`from`) and the right vertex it was reached
/// through (`via`). A left vertex with every candidate read goes back to the one it was reached from; the root
/// with every candidate read has no augmenting path, and the run fails.
///
/// A left vertex is entered only through its partner, which is seen when it is entered, so each round
/// enters a left vertex at most once and the search needs no visited set for left vertices. Stamping
/// `seen` with the root clears it for the next round without a write. Recursion is the chain of `from`,
/// and each left vertex keeps the position of the last candidate it has read (`cursor`).
///
/// The steps of `TLCTraceParser.matchesUnordered` before this machine replaced it, and where each one is
/// here (the caller numbers the raw values as left vertices and the typed values as right vertices, and
/// lists for each raw value the typed values it matches, in order):
///
/// | Statement of the hand-written code                                        | Here |
/// |---------------------------------------------------------------------------|------|
/// | `raw.indices.allSatisfy { index in`, stopping at the first false           | `nextLeft`: `root += 1` while `!failed` |
/// | `var visited = Set<Int>()`                                                 | `nextLeft`: a new `root`; seen in this round is `seen[r] == root` |
/// | `assign(index, ...)`: `for candidate in candidates[index]`                 | `nextLeft`: `cursor[root] = offsets[root]`, `current = root`; `scan` reads `targets[cursor[current] + 1]` |
/// | `where visited.insert(candidate).inserted`                                 | `scan`: `seen[candidate] == root` skips; otherwise the candidate is seen, by `scan` when it is free and by `descend` when it is owned |
/// | `if let previous = owners[candidate], !assign(previous, ...)`               | `scan` goes to `descend`, which makes `previous = owner[candidate]` current, with `from` and `via` |
/// | `{ continue }`                                                             | `scan` with every candidate of `current` read goes back to `from[current]`, which reads its next candidate |
/// | `owners[candidate] = index`, `return true`                                 | `augment`: `owner[gift] = walker`, then the same one level up, through `via` and `from`, to the root |
/// | `return false` from the outermost `assign`                                 | `scan` with every candidate of the root read: `failed = true` |
///
/// So the machine reads the candidates in the same order, makes the same choices and ends with the same
/// owners, and it fails for the same left vertex.
///
/// A step that branches writes its array elements inside the branches: the generated run changes an
/// array's own buffer for an element write in a branch or in a step without branches.
@Fair
@TLAModel
struct BipartiteMatching {
    enum Location: String, CaseIterable, Sendable {
        case nextLeft, finish, scan, descend, augment
        case done = "Done"
    }

    let leftCount: Int
    let rightCount: Int
    /// One entry for each left vertex and one more: the number of candidates of earlier left vertices.
    let offsets: [Int]
    let targets: [Int]

    /// The right vertex matched to each left vertex; zero for a left vertex with no partner.
    private(set) var partner: [Int]
    /// The left vertex matched to each right vertex; zero for a free right vertex.
    private(set) var owner: [Int]
    /// The root of the last round that read each right vertex as a candidate; zero for one never read.
    private(set) var seen: [Int]
    /// The left vertex each left vertex was last entered from; zero for one never entered from another.
    private(set) var from: [Int]
    /// The right vertex each left vertex was last entered through; zero where `from` is zero.
    private(set) var via: [Int]
    /// The position in `targets` of the last candidate each left vertex has read in the round that
    /// entered it last.
    private(set) var cursor: [Int]
    /// The left vertex of the current round. Every left vertex before it has a partner.
    private(set) var root: Int = 0
    /// The left vertex whose candidates are being read; zero between two rounds.
    private(set) var current: Int = 0
    /// The candidate read last.
    private(set) var candidate: Int = 0
    /// While a path is augmented: the left vertex that takes `gift`. Zero otherwise.
    private(set) var walker: Int = 0
    /// While a path is augmented: the right vertex `walker` takes. Zero otherwise.
    private(set) var gift: Int = 0
    /// The root has no augmenting path.
    private(set) var failed: Bool = false
    private(set) var pc: Location = .nextLeft

    init(leftCount: Int, rightCount: Int, offsets: [Int], targets: [Int]) {
        self.leftCount = leftCount
        self.rightCount = rightCount
        self.offsets = offsets
        self.targets = targets
        partner = Array(repeating: 0, count: leftCount)
        owner = Array(repeating: 0, count: rightCount)
        seen = Array(repeating: 0, count: rightCount)
        from = Array(repeating: 0, count: leftCount)
        via = Array(repeating: 0, count: leftCount)
        cursor = Array(repeating: 0, count: leftCount)
    }

    // One run of candidates for each left vertex, in number order, and every candidate is a right vertex.
    @Assumption var validConfiguration: Bool {
        leftCount >= 0 && rightCount >= 0 && offsets.count == leftCount + 1
            && offsets[0] == 0 && offsets[leftCount] == targets.count
            && (0..<leftCount).allSatisfy { left in
                offsets[left] <= offsets[(left + 1)]
            }
            && (0..<targets.count).allSatisfy { position in
                targets[position] >= 1 && targets[position] <= rightCount
            }
    }

    @Action("nextLeft") mutating func nextLeft() throws {
        try require(pc == .nextLeft)
        if root < leftCount && !failed {
            root += 1
            cursor[root - 1] = offsets[root - 1]
            current = root
            pc = .scan
        } else {
            pc = .finish
        }
    }

    @Action("finish") mutating func finish() throws {
        try require(pc == .finish)
        pc = .done
    }

    @Action("scan") mutating func scan() throws {
        try require(pc == .scan)
        if cursor[current - 1] == offsets[current] {
            if current == root {
                failed = true
                current = 0
                pc = .nextLeft
            } else {
                current = from[current - 1]
                pc = .scan
            }
        } else {
            candidate = targets[cursor[current - 1]]
            if seen[candidate - 1] == root {
                cursor[current - 1] += 1
                pc = .scan
            } else if owner[candidate - 1] == 0 {
                cursor[current - 1] += 1
                seen[candidate - 1] = root
                walker = current
                gift = candidate
                pc = .augment
            } else {
                cursor[current - 1] += 1
                pc = .descend
            }
        }
    }

    @Action("descend") mutating func descend() throws {
        try require(pc == .descend)
        seen[candidate - 1] = root
        from[owner[candidate - 1] - 1] = current
        via[owner[candidate - 1] - 1] = candidate
        cursor[owner[candidate - 1] - 1] = offsets[owner[candidate - 1] - 1]
        current = owner[candidate - 1]
        pc = .scan
    }

    @Action("augment") mutating func augment() throws {
        try require(pc == .augment)
        if walker == root {
            owner[gift - 1] = walker
            partner[walker - 1] = gift
            walker = 0
            gift = 0
            current = 0
            pc = .nextLeft
        } else {
            owner[gift - 1] = walker
            partner[walker - 1] = gift
            gift = via[walker - 1]
            walker = from[walker - 1]
            pc = .augment
        }
    }

    // swiftlint:disable:next identifier_name
    @Action("Terminating") mutating func Terminating() throws {
        try require(pc == .done)
    }

    @Invariant("cursorsStayInRange") var cursorsStayInRange: Bool {
        partner.count == leftCount && from.count == leftCount
            && via.count == leftCount && cursor.count == leftCount
            && owner.count == rightCount && seen.count == rightCount
            && root >= 0 && root <= leftCount
            && current >= 0 && current <= root
            && walker >= 0 && walker <= root
            && candidate >= 0 && candidate <= rightCount
            && gift >= 0 && gift <= rightCount
            && (0..<rightCount).allSatisfy { right in
                seen[right] >= 0 && seen[right] <= root
                    && owner[right] >= 0 && owner[right] < root + 1
            }
            && (0..<leftCount).allSatisfy { left in
                partner[left] >= 0 && partner[left] <= rightCount
                    && from[left] >= 0 && from[left] <= leftCount
                    && via[left] >= 0 && via[left] <= rightCount
                    && (((left + 1) > root && cursor[left] == 0)
                        || (cursor[left] >= offsets[left]
                            && cursor[left] <= offsets[(left + 1)]))
            }
            && (current == 0
                || (cursor[current - 1] >= offsets[current - 1]
                    && cursor[current - 1] <= offsets[current]))
    }

    // The matching is a partial injection along candidate edges: each partner is a candidate of its
    // left vertex and is owned by it, and each owned right vertex is its owner's partner, except
    // the right vertex an augmentation is about to hand on, which its old owner has given up.
    @Invariant("matchingIsAPartialInjectionOfCandidates") var matchingIsAPartialInjectionOfCandidates: Bool {
        (0..<leftCount).allSatisfy { left in
            partner[left] == 0
                || (owner[partner[left] - 1] == (left + 1)
                    && (offsets[left]..<offsets[(left + 1)]).contains { position in
                        targets[position] == partner[left]
                    })
        }
        && (0..<rightCount).allSatisfy { right in
            owner[right] == 0 || partner[owner[right] - 1] == (right + 1)
                || (walker != 0 && (right + 1) == gift)
        }
    }

    // Rounds go in number order: every left vertex before the root has a partner, and every one
    // after it has none and has never been entered.
    @Invariant("leftVerticesBeforeTheRootAreMatched") var leftVerticesBeforeTheRootAreMatched: Bool {
        (0..<leftCount).allSatisfy { left in
            ((left + 1) >= root || partner[left] > 0)
                && ((left + 1) <= root || (partner[left] == 0 && from[left] == 0))
        }
        && (root == 0 || from[root - 1] == 0)
    }

    // During a search, every right vertex the round has seen is free only if it is the one being
    // handed on, and its owner was entered through it from a left vertex the round has entered,
    // which had read it: the root or the owner of another seen right vertex.
    @Invariant("searchFollowsAlternatingPaths") var searchFollowsAlternatingPaths: Bool {
        walker != 0 || current == 0
            || (0..<rightCount).allSatisfy { right in
                seen[right] != root || root == 0
                    || (owner[right] != 0 && via[owner[right] - 1] == (right + 1)
                        && from[owner[right] - 1] != 0
                        && (from[owner[right] - 1] == root
                            || seen[partner[from[owner[right] - 1] - 1] - 1] == root)
                        && (offsets[from[owner[right] - 1] - 1]..<cursor[from[owner[right] - 1] - 1]).contains { position in
                            targets[position] == (right + 1)
                        })
            }
    }

    // An augmentation walks from the left vertex that found a free right vertex back to the root:
    // the walker was entered by the round, and the right vertex it takes was read by it.
    @Invariant("augmentationWalksBackToTheRoot") var augmentationWalksBackToTheRoot: Bool {
        walker == 0
            || ((walker == root || seen[via[walker - 1] - 1] == root)
                && seen[gift - 1] == root
                && (offsets[walker - 1]..<offsets[walker])
                    .contains { position in targets[position] == gift })
    }

    // A failed round is a certificate that no matching gives every left vertex a partner. The left
    // vertices it entered are the root and the owners of the right vertices it saw. Every
    // candidate of each of them is seen and owned, so their candidates are matched to the entered
    // vertices other than the root: one right vertex fewer than there are left vertices (Hall).
    @Invariant("failureIsAHallViolation") var failureIsAHallViolation: Bool {
        !failed || (
            root > 0 && partner[root - 1] == 0
                && (offsets[root - 1]..<offsets[root])
                    .allSatisfy { position in
                        seen[targets[position] - 1] == root
                            && owner[targets[position] - 1] != 0
                    }
                && (0..<rightCount).allSatisfy { right in
                    seen[right] != root
                        || (owner[right] != 0
                            && (offsets[owner[right] - 1]..<offsets[owner[right]]).allSatisfy { position in
                                seen[targets[position] - 1] == root
                                    && owner[targets[position] - 1] != 0
                            })
                }
        )
    }

    // A run that ends without failing matches every left vertex.
    @Invariant("finishedRunMatchesEveryLeftVertex") var finishedRunMatchesEveryLeftVertex: Bool {
        pc != .done || failed || (
            walker == 0 && current == 0
                && (0..<leftCount).allSatisfy { left in partner[left] > 0 }
        )
    }

    @Temporal("terminates") var terminates: TemporalProperty { .eventually(pc == .done) }
}

extension BipartiteMatching.Configuration {
    /// Left vertices numbered from one: `candidates[l - 1]` lists the right vertices left vertex `l` may be
    /// matched to, from one through `rightCount`, in the order the search reads them.
    init(candidates: [[Int]], rightCount: Int) {
        self.init(leftCount: candidates.count, rightCount: rightCount,
                  offsets: candidates.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
                  targets: Array(candidates.joined()))
    }

    /// A step limit no run reaches. `nextLeft` runs once for each round and once to leave the loop. In one
    /// round each left vertex is entered at most once (one `descend`), finishes its scan at most once, and
    /// takes part in the augmentation at most once; each candidate is read at most once.
    var stepBound: Int { leftCount * (targets.count + 3 * leftCount + 1) + 4 }
}
