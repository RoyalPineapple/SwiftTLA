import SwiftTLA
import SwiftTLAMacros

/// Find a distinct right-hand partner for every left-hand item, or explain why that is impossible.
///
/// ## What this solves
///
/// When comparing an unordered collection of raw TLC trace values with typed Swift values, one raw value may match several typed values. Assigning the first available match can leave another item with no match even though a full assignment exists. For example, suppose item 1 can match A or B and item 2 can match only A. If item 1 already owns A, move it to B and give A to item 2.
///
/// This is a bipartite graph, a graph with a left and a right group and edges only between groups. Kuhn's algorithm finds an assignment by searching for an augmenting path. Such a path alternates between candidate matches and existing matches. Reassigning the existing matches along it frees a partner for the next left item.
///
/// ## Input and result
///
/// The left vertices have IDs from 1 through `leftCount` and the right vertices from 1 through `rightCount`. The candidates of left vertex `l` occupy `offsets[l - 1]..<offsets[l]` in the Swift array `targets`. The search reads them in this order and allows repeated candidates.
///
/// `partner[l - 1]` is the right vertex paired with left vertex `l`. `owner[r - 1]` is the left vertex paired with right vertex `r`. Zero means unassigned in either array. When the machine finishes with `failed == false`, every left vertex has a partner. When it finishes with `failed == true`, `root` identifies the first left vertex for which no path could be found.
///
/// ## How to read the steps
///
/// - `nextLeft` starts a search for the next left vertex, in number order. The selected ID also identifies this round of the search.
/// - `scan` reads the next candidate from `current`, skipping any right vertex that this round has already seen.
/// - For an occupied candidate, `scan` continues the search from its current owner in the same step. `from` remembers the preceding left vertex and `via` remembers the right vertex between them.
/// - When all candidates of a left vertex are exhausted, the search resumes at its predecessor. Exhausting the candidates at `root` ends the search with no path.
/// - A free candidate ends the search with a path. `foundPath` says which way the search ended; with no path it sets `failed` and the run stops.
/// - `augment` walks back along the path and reassigns the right vertices, all the way to `root`.
///
/// The search implements recursion with arrays. `cursor` records how far each left vertex has read its candidates. Each left vertex is entered through its own partner, which is marked seen at that moment. Thus each left vertex is entered at most once per round and no separate left-vertex visited set is needed. A right vertex is seen in this round when `seen[r - 1] == root`. The next round has a new root ID, so no array needs to be cleared.
///
/// ## What the checks establish
///
/// At each step the recorded matching uses available candidate edges and assigns distinct right vertices. Every left vertex before the current root is already matched. The search and reassignment must follow the alternating path. If the run fails, `failureIsAHallViolation` checks that the visited left vertices have fewer distinct neighboring right vertices than their number. This gives a concrete reason why no complete matching exists. On success every left vertex is matched. `terminates` checks that the search finishes: the process is weakly fair, and each round reads each candidate and enters and augments each left vertex at most once.
///
/// The steps of `TLCTraceParser.matchesUnordered` before this machine replaced it, and where each one is
/// here (the caller numbers the raw values as left vertices and the typed values as right vertices, and
/// lists for each raw value the typed values it matches, in order):
///
/// | Statement of the hand-written code                                        | Here |
/// |---------------------------------------------------------------------------|------|
/// | `raw.indices.allSatisfy { index in`, stopping at the first false           | `nextLeft`: `root += 1`; the run stops when `foundPath` is false |
/// | `var visited = Set<Int>()`                                                 | `nextLeft`: a new `root`; seen in this round is `seen[r] == root` |
/// | `assign(index, ...)`: `for candidate in candidates[index]`                 | `nextLeft`: `cursor[root] = offsets[root]`, `current = root`; `scan` reads `targets[cursor[current] + 1]` |
/// | `where visited.insert(candidate).inserted`                                 | `scan`: `seen[candidate] == root` skips; otherwise `scan` marks the candidate seen |
/// | `if let previous = owners[candidate], !assign(previous, ...)`               | `scan` makes `previous = owner[candidate]` current, with `from` and `via` |
/// | `{ continue }`                                                             | `scan` with every candidate of `current` read goes back to `from[current]`, which reads its next candidate |
/// | `owners[candidate] = index`, `return true`                                 | `foundPath`, then `augment`: `owner[gift] = walker`, then the same one level up, through `via` and `from`, to the root |
/// | `return false` from the outermost `assign`                                 | `scan` with every candidate of the root read; then `foundPath`: `failed = true` |
///
/// So the machine reads the candidates in the same order, makes the same choices and ends with the same
/// owners, and it fails for the same left vertex.
@TLAModel
struct BipartiteMatching {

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
            && (0..<targets.count).allSatisfy { slot in
                targets[slot] >= 1 && targets[slot] <= rightCount
            }
    }

    /// One round for each left vertex, in number order: search for a free right vertex, then hand it back along the
    /// path to the root. The rounds stop at the first left vertex with no augmenting path.
    @Process private static func run() async throws {
        while try await nextLeft() {
            while try await scan() {}
            guard try await foundPath() else { return }
            while try await augment() {}
        }
    }

    /// Starts the round of the next left vertex; says false after the last one.
    @Step private mutating func nextLeft() -> Bool {
        if root == leftCount { return false }
        root += 1
        cursor[root - 1] = offsets[root - 1]
        current = root
        return true
    }

    /// Reads the next candidate of `current`. Says true while the search goes on (a seen candidate skipped, an owned
    /// one descended into, or a finished vertex left for its predecessor), and false once it found a free candidate
    /// or the root has read every candidate.
    @Step private mutating func scan() -> Bool {
        if cursor[current - 1] == offsets[current] {
            if current == root {
                current = 0
                return false
            }
            current = from[current - 1]
            return true
        }
        candidate = targets[cursor[current - 1]]
        if seen[candidate - 1] == root {
            cursor[current - 1] += 1
            return true
        }
        if owner[candidate - 1] == 0 {
            cursor[current - 1] += 1
            seen[candidate - 1] = root
            walker = current
            gift = candidate
            return false
        }
        cursor[current - 1] += 1
        seen[candidate - 1] = root
        from[owner[candidate - 1] - 1] = current
        via[owner[candidate - 1] - 1] = candidate
        cursor[owner[candidate - 1] - 1] = offsets[owner[candidate - 1] - 1]
        current = owner[candidate - 1]
        return true
    }

    /// Whether the search found a free right vertex, `gift`, for `walker`. Otherwise the root has no augmenting
    /// path: the round failed.
    @Step private mutating func foundPath() -> Bool {
        if walker == 0 {
            failed = true
            return false
        }
        return true
    }

    /// Hands `gift` to `walker` and moves one level up the path; says false once the root has its partner.
    @Step private mutating func augment() -> Bool {
        owner[gift - 1] = walker
        partner[walker - 1] = gift
        if walker == root {
            walker = 0
            gift = 0
            current = 0
            return false
        }
        gift = via[walker - 1]
        walker = from[walker - 1]
        return true
    }

    @Invariant var cursorsStayInRange: Bool {
        let leftShape: Bool = partner.count == leftCount && from.count == leftCount
            && via.count == leftCount && cursor.count == leftCount
        let shape: Bool = leftShape && owner.count == rightCount && seen.count == rightCount
        let pathInRange: Bool = shape && root >= 0 && root <= leftCount
            && current >= 0 && current <= root
            && walker >= 0 && walker <= root
        let endpointsInRange: Bool = pathInRange && candidate >= 0 && candidate <= rightCount
            && gift >= 0 && gift <= rightCount
        let rightInRange: Bool = endpointsInRange && (0..<rightCount).allSatisfy { right in
            seen[right] >= 0 && seen[right] <= root
                && owner[right] >= 0 && owner[right] < root + 1
        }
        let leftInRange: Bool = rightInRange && (0..<leftCount).allSatisfy { left in
            let linksInRange: Bool = partner[left] >= 0 && partner[left] <= rightCount
                && from[left] >= 0 && from[left] <= leftCount
                && via[left] >= 0 && via[left] <= rightCount
            return linksInRange && (((left + 1) > root && cursor[left] == 0)
                || (cursor[left] >= offsets[left] && cursor[left] <= offsets[(left + 1)]))
        }
        return leftInRange && (current == 0
            || (cursor[current - 1] >= offsets[current - 1] && cursor[current - 1] <= offsets[current]))
    }

    // The matching is a partial injection along candidate edges: each partner is a candidate of its
    // left vertex and is owned by it, and each owned right vertex is its owner's partner, except
    // the right vertex an augmentation is about to hand on, which its old owner has given up.
    @Invariant var matchingIsAPartialInjectionOfCandidates: Bool {
        (0..<leftCount).allSatisfy { left in
            partner[left] == 0
                || (owner[partner[left] - 1] == (left + 1)
                    && (offsets[left]..<offsets[(left + 1)]).contains { slot in
                        targets[slot] == partner[left]
                    })
        }
        && (0..<rightCount).allSatisfy { right in
            owner[right] == 0 || partner[owner[right] - 1] == (right + 1)
                || (walker != 0 && (right + 1) == gift)
        }
    }

    // Rounds go in number order: every left vertex before the root has a partner, and every one
    // after it has none and has never been entered.
    @Invariant var leftVerticesBeforeTheRootAreMatched: Bool {
        let matchedPrefix: Bool = (0..<leftCount).allSatisfy { left in
            let vertex: Int = left + 1
            let matched: Bool = vertex >= root || partner[left] > 0
            return matched && (vertex <= root || (partner[left] == 0 && from[left] == 0))
        }
        return matchedPrefix && (root == 0 || from[root - 1] == 0)
    }

    // During a search, every right vertex the round has seen is free only if it is the one being
    // handed on, and its owner was entered through it from a left vertex the round has entered,
    // which had read it: the root or the owner of another seen right vertex.
    @Invariant var searchFollowsAlternatingPaths: Bool {
        if walker != 0 || current == 0 { return true }
        return (0..<rightCount).allSatisfy { right in
            if seen[right] != root || root == 0 { return true }
            let left: Int = owner[right]
            guard left != 0 && via[left - 1] == right + 1 else { return false }
            let source: Int = from[left - 1]
            guard source != 0 else { return false }
            let entered: Bool = source == root || seen[partner[source - 1] - 1] == root
            return entered && (offsets[source - 1]..<cursor[source - 1]).contains { slot in
                targets[slot] == right + 1
            }
        }
    }

    // An augmentation walks from the left vertex that found a free right vertex back to the root:
    // the walker was entered by the round, and the right vertex it takes was read by it.
    @Invariant var augmentationWalksBackToTheRoot: Bool {
        walker == 0
            || ((walker == root || seen[via[walker - 1] - 1] == root)
                && seen[gift - 1] == root
                && (offsets[walker - 1]..<offsets[walker])
                    .contains { slot in targets[slot] == gift })
    }

    // A failed round is a certificate that no matching gives every left vertex a partner. The left
    // vertices it entered are the root and the owners of the right vertices it saw. Every
    // candidate of each of them is seen and owned, so their candidates are matched to the entered
    // vertices other than the root: one right vertex fewer than there are left vertices (Hall).
    // The certificate holds as soon as the search ends with no path, before `foundPath` reports it.
    @Invariant var failureIsAHallViolation: Bool {
        let exhausted = failed || (position == .foundPath && walker == 0)
        return !exhausted || (
            root > 0 && partner[root - 1] == 0
                && (offsets[root - 1]..<offsets[root])
                    .allSatisfy { slot in
                        seen[targets[slot] - 1] == root
                            && owner[targets[slot] - 1] != 0
                    }
                && (0..<rightCount).allSatisfy { right in
                    seen[right] != root
                        || (owner[right] != 0
                            && (offsets[owner[right] - 1]..<offsets[owner[right]]).allSatisfy { slot in
                                seen[targets[slot] - 1] == root
                                    && owner[targets[slot] - 1] != 0
                            })
                }
        )
    }

    // A run that ends without failing matches every left vertex.
    @Invariant var finishedRunMatchesEveryLeftVertex: Bool {
        position != .finished || failed || (
            walker == 0 && current == 0
                && (0..<leftCount).allSatisfy { left in partner[left] > 0 }
        )
    }

    @Temporal var terminates: TemporalProperty { .eventually(position == .finished) }
}

extension BipartiteMatching.Configuration {
    /// Left vertices numbered from one: `candidates[l - 1]` lists the right vertices left vertex `l` may be
    /// matched to, from one through `rightCount`, in the order the search reads them.
    init(candidates: [[Int]], rightCount: Int) {
        self.init(leftCount: candidates.count, rightCount: rightCount,
                  offsets: candidates.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
                  targets: Array(candidates.joined()))
    }

    /// A step limit no run reaches. `nextLeft` runs once for each round and once to leave the loop, and
    /// `foundPath` once for each round. In one round `scan` reads each candidate at most once, which is also how
    /// a left vertex is entered, and finishes each left vertex at most once; `augment` hands on at most one
    /// right vertex for each left vertex.
    var stepBound: Int { leftCount * (targets.count + 2 * leftCount + 2) + 2 }
}
