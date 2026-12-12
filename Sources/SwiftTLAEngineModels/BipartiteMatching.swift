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
@TLAModel
enum BipartiteMatching {
    struct Configuration: Sendable {
        let leftCount: Int
        let rightCount: Int
        /// One entry for each left vertex and one more: the number of candidates of earlier left vertices.
        let offsets: [Int]
        let targets: [Int]
    }

    struct State {
        /// The right vertex matched to each left vertex; zero for a left vertex with no partner.
        var partner: [Int]
        /// The left vertex matched to each right vertex; zero for a free right vertex.
        var owner: [Int]
        /// The root of the last round that read each right vertex as a candidate; zero for one never read.
        var seen: [Int]
        /// The left vertex each left vertex was last entered from; zero for one never entered from another.
        var from: [Int]
        /// The right vertex each left vertex was last entered through; zero where `from` is zero.
        var via: [Int]
        /// The position in `targets` of the last candidate each left vertex has read in the round that
        /// entered it last.
        var cursor: [Int]
        /// The left vertex of the current round. Every left vertex before it has a partner.
        var root: Int = 0
        /// The left vertex whose candidates are being read; zero between two rounds.
        var current: Int = 0
        /// The candidate read last.
        var candidate: Int = 0
        /// While a path is augmented: the left vertex that takes `gift`. Zero otherwise.
        var walker: Int = 0
        /// While a path is augmented: the right vertex `walker` takes. Zero otherwise.
        var gift: Int = 0
        /// The root has no augmenting path.
        var failed: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case nextLeft
        case finish
        case scan
        case descend
        case augment
        // The compiler names the action that ends an algorithm.
        // swiftlint:disable:next identifier_name
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self,
              named: "BipartiteMatching") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                partner: .value(SequenceMapping(length: config.leftCount) { _ in 0 }),
                owner: .value(SequenceMapping(length: config.rightCount) { _ in 0 }),
                seen: .value(SequenceMapping(length: config.rightCount) { _ in 0 }),
                from: .value(SequenceMapping(length: config.leftCount) { _ in 0 }),
                via: .value(SequenceMapping(length: config.leftCount) { _ in 0 }),
                cursor: .value(SequenceMapping(length: config.leftCount) { _ in 0 }))

            // One run of candidates for each left vertex, in number order, and every candidate is a right vertex.
            Assume(
                config.leftCount >= 0 && config.rightCount >= 0 && config.offsets.count == config.leftCount + 1
                    && config.offsets[1] == 0 && config.offsets[config.leftCount + 1] == config.targets.count
                    && IntRange(1, through: config.leftCount).allSatisfy { left in
                        config.offsets[left] <= config.offsets[left + 1]
                    }
                    && IntRange(1, through: config.targets.count).allSatisfy { position in
                        config.targets[position] >= 1 && config.targets[position] <= config.rightCount
                    }
            )

            Algorithm("BipartiteMatching", fairness: .weak) {
                While(Action.nextLeft, state.root < config.leftCount && !state.failed) {
                    state.root += 1
                    state.cursor[state.root].set(config.offsets[state.root])
                    state.current.set(state.root)
                    Goto(Action.scan)
                }
                Do(Action.finish) {
                    Stop()
                }
                Do(Action.scan) {
                    If(state.cursor[state.current] == config.offsets[state.current + 1]) {
                        If(state.current == state.root) {
                            state.failed.set(true)
                            state.current.set(0)
                            Goto(Action.nextLeft)
                        } else: {
                            state.current.set(state.from[state.current])
                            Goto(Action.scan)
                        }
                    } else: {
                        state.candidate.set(config.targets[state.cursor[state.current] + 1])
                        If(state.seen[state.candidate] == state.root) {
                            state.cursor[state.current] += 1
                            Goto(Action.scan)
                        }.ElseIf(state.owner[state.candidate] == 0) {
                            state.cursor[state.current] += 1
                            state.seen[state.candidate].set(state.root)
                            state.walker.set(state.current)
                            state.gift.set(state.candidate)
                            Goto(Action.augment)
                        } else: {
                            state.cursor[state.current] += 1
                            Goto(Action.descend)
                        }
                    }
                }
                Do(Action.descend) {
                    state.seen[state.candidate].set(state.root)
                    state.from[state.owner[state.candidate]].set(state.current)
                    state.via[state.owner[state.candidate]].set(state.candidate)
                    state.cursor[state.owner[state.candidate]].set(config.offsets[state.owner[state.candidate]])
                    state.current.set(state.owner[state.candidate])
                    Goto(Action.scan)
                }
                Do(Action.augment) {
                    If(state.walker == state.root) {
                        state.owner[state.gift].set(state.walker)
                        state.partner[state.walker].set(state.gift)
                        state.walker.set(0)
                        state.gift.set(0)
                        state.current.set(0)
                        Goto(Action.nextLeft)
                    } else: {
                        state.owner[state.gift].set(state.walker)
                        state.partner[state.walker].set(state.gift)
                        state.gift.set(state.via[state.walker])
                        state.walker.set(state.from[state.walker])
                        Goto(Action.augment)
                    }
                }

                Invariant("cursorsStayInRange") {
                    state.partner.count == config.leftCount && state.from.count == config.leftCount
                        && state.via.count == config.leftCount && state.cursor.count == config.leftCount
                        && state.owner.count == config.rightCount && state.seen.count == config.rightCount
                        && state.root >= 0 && state.root <= config.leftCount
                        && state.current >= 0 && state.current <= state.root
                        && state.walker >= 0 && state.walker <= state.root
                        && state.candidate >= 0 && state.candidate <= config.rightCount
                        && state.gift >= 0 && state.gift <= config.rightCount
                        && IntRange(1, through: config.rightCount).allSatisfy { right in
                            state.seen[right] >= 0 && state.seen[right] <= state.root
                                && state.owner[right] >= 0 && state.owner[right] < state.root + 1
                        }
                        && IntRange(1, through: config.leftCount).allSatisfy { left in
                            state.partner[left] >= 0 && state.partner[left] <= config.rightCount
                                && state.from[left] >= 0 && state.from[left] <= config.leftCount
                                && state.via[left] >= 0 && state.via[left] <= config.rightCount
                                && ((left > state.root && state.cursor[left] == 0)
                                    || (state.cursor[left] >= config.offsets[left]
                                        && state.cursor[left] <= config.offsets[left + 1]))
                        }
                        && (state.current == 0
                            || (state.cursor[state.current] >= config.offsets[state.current]
                                && state.cursor[state.current] <= config.offsets[state.current + 1]))
                }
                // The matching is a partial injection along candidate edges: each partner is a candidate of its
                // left vertex and is owned by it, and each owned right vertex is its owner's partner, except
                // the right vertex an augmentation is about to hand on, which its old owner has given up.
                Invariant("matchingIsAPartialInjectionOfCandidates") {
                    IntRange(1, through: config.leftCount).allSatisfy { left in
                        state.partner[left] == 0
                            || (state.owner[state.partner[left]] == left
                                && IntRange(config.offsets[left] + 1, through: config.offsets[left + 1]).contains { position in
                                    config.targets[position] == state.partner[left]
                                })
                    }
                    && IntRange(1, through: config.rightCount).allSatisfy { right in
                        state.owner[right] == 0 || state.partner[state.owner[right]] == right
                            || (state.walker != 0 && right == state.gift)
                    }
                }
                // Rounds go in number order: every left vertex before the root has a partner, and every one
                // after it has none and has never been entered.
                Invariant("leftVerticesBeforeTheRootAreMatched") {
                    IntRange(1, through: config.leftCount).allSatisfy { left in
                        (left >= state.root || state.partner[left] > 0)
                            && (left <= state.root || (state.partner[left] == 0 && state.from[left] == 0))
                    }
                    && (state.root == 0 || state.from[state.root] == 0)
                }
                // During a search, every right vertex the round has seen is free only if it is the one being
                // handed on, and its owner was entered through it from a left vertex the round has entered,
                // which had read it: the root or the owner of another seen right vertex.
                Invariant("searchFollowsAlternatingPaths") {
                    state.walker != 0 || state.current == 0
                        || IntRange(1, through: config.rightCount).allSatisfy { right in
                            state.seen[right] != state.root || state.root == 0
                                || (state.owner[right] != 0 && state.via[state.owner[right]] == right
                                    && state.from[state.owner[right]] != 0
                                    && (state.from[state.owner[right]] == state.root
                                        || state.seen[state.partner[state.from[state.owner[right]]]] == state.root)
                                    && IntRange(config.offsets[state.from[state.owner[right]]] + 1,
                                                through: state.cursor[state.from[state.owner[right]]]).contains { position in
                                        config.targets[position] == right
                                    })
                        }
                }
                // An augmentation walks from the left vertex that found a free right vertex back to the root:
                // the walker was entered by the round, and the right vertex it takes was read by it.
                Invariant("augmentationWalksBackToTheRoot") {
                    state.walker == 0
                        || ((state.walker == state.root || state.seen[state.via[state.walker]] == state.root)
                            && state.seen[state.gift] == state.root
                            && IntRange(config.offsets[state.walker] + 1, through: config.offsets[state.walker + 1])
                                .contains { position in config.targets[position] == state.gift })
                }
                // A failed round is a certificate that no matching gives every left vertex a partner. The left
                // vertices it entered are the root and the owners of the right vertices it saw. Every
                // candidate of each of them is seen and owned, so their candidates are matched to the entered
                // vertices other than the root: one right vertex fewer than there are left vertices (Hall).
                Invariant("failureIsAHallViolation") {
                    !state.failed || (
                        state.root > 0 && state.partner[state.root] == 0
                            && IntRange(config.offsets[state.root] + 1, through: config.offsets[state.root + 1])
                                .allSatisfy { position in
                                    state.seen[config.targets[position]] == state.root
                                        && state.owner[config.targets[position]] != 0
                                }
                            && IntRange(1, through: config.rightCount).allSatisfy { right in
                                state.seen[right] != state.root
                                    || (state.owner[right] != 0
                                        && IntRange(config.offsets[state.owner[right]] + 1,
                                                    through: config.offsets[state.owner[right] + 1]).allSatisfy { position in
                                            state.seen[config.targets[position]] == state.root
                                                && state.owner[config.targets[position]] != 0
                                        })
                            }
                    )
                }
                // A run that ends without failing matches every left vertex.
                Invariant("finishedRunMatchesEveryLeftVertex") {
                    !Finished() || state.failed || (
                        state.walker == 0 && state.current == 0
                            && IntRange(1, through: config.leftCount).allSatisfy { left in state.partner[left] > 0 }
                    )
                }
                Eventually("terminates", Finished())
            }
        }
    }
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
