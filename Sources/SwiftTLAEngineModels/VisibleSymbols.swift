import SwiftTLA
import SwiftTLAMacros

/// The symbols each module makes visible, folded in dependency order, or the first symbol that two
/// declarations or relationships make visible twice.
///
/// Modules are numbered from one in dependency order: every relationship leads to a module with a
/// smaller number. A name is a chain of atoms: the parts of the name between the `!` that join a
/// namespace to the name it qualifies. Atoms are numbered from one to `atomCount`. Chains are numbered
/// from one; chain `c` is positions `chainOffsets[c] + 1` through `chainOffsets[c + 1]` of `chainAtoms`.
///
/// The local symbols of module `m` are positions `localOffsets[m] + 1` through `localOffsets[m + 1]` of
/// `locals`, each a chain of at least one atom. The relationships of module `m` are positions
/// `edgeOffsets[m] + 1` through `edgeOffsets[m + 1]` of `edgeTargets` (the module) and `edgeChains`
/// (the namespace it qualifies every symbol with: an empty chain for an import).
///
/// A symbol is a number. An atom is its own number; the symbol `a!s`, for an atom `a` and a symbol `s`,
/// is `atomCount + k` for the entry `k` of the intern table that holds the pair `(a, s)`. `intern` adds a
/// pair the first time it is needed, so two symbols are equal exactly when their names are equal.
/// `qualify` applies the atoms of a chain to `value` from the last to the first.
///
/// For each module in order, `nextLocal` adds each local symbol and `nextEdge` and `nextMember` add each
/// visible symbol of each related module, qualified by the relationship's chain. `insert` stops the run
/// at the first symbol the module already shows: `clash` is that symbol, and `module`, `fromEdge` and
/// `edge` (or `local`) say where it came from. A module's visible symbols are positions
/// `start[m] + 1` through `start[m + 1]` of `members`, in the order they were added.
///
/// The statements of a step run in order, and each reads what the ones before it wrote.
///
/// It replaces `ModuleLinker.validateImportedSymbols`. Each line of that code maps to a step:
///
///     for entry in entries {                                  -> `nextModule`
///         var symbols = Set(recursiveFuncs + definitions)     -> `nextLocal`, `insert`
///         if let duplicate = firstDuplicate(in: localSymbols) -> `insert` meets a local twice
///         for edge in importsByModule[entry.module.name] {    -> `nextEdge`
///             imported.map { "\(namespace)!\($0)" }           -> `nextMember`, `qualify`, `intern`
///             instanceSymbols.first(where: symbols.contains)  -> `insert`; the clash is `clash`
///             symbols.formUnion(...)                          -> `insert`: `members.append`
///         exportedSymbols[entry.module.name] = symbols        -> `nextModule`: `start`
///
/// The hand-written code reported the first clashing symbol in the iteration order of a `Set`, which
/// is not fixed; this one reports the first in the order the related module added its symbols.
@TLAModel
package enum VisibleSymbols {
    package struct Configuration: Sendable {
        package let atomCount: Int
        package let chainOffsets: [Int]
        package let chainAtoms: [Int]
        package let moduleCount: Int
        package let localOffsets: [Int]
        package let locals: [Int]
        package let edgeOffsets: [Int]
        package let edgeTargets: [Int]
        package let edgeChains: [Int]
    }

    package struct State {
        /// Where each module's visible symbols start in `members`: `start[m] + 1` is the first.
        package var start: [Int]
        package var members: [Int] = []
        /// The intern table: entry `k` is the symbol `atomCount + k`, the atom `pairAtoms[k]` joined to the
        /// symbol `pairSymbols[k]`.
        package var pairAtoms: [Int] = []
        package var pairSymbols: [Int] = []
        /// The module being folded.
        package var module: Int = 0
        /// The position in `locals` of the local symbol read last.
        package var local: Int = 0
        /// The position in `edgeTargets` of the relationship read last.
        package var edge: Int = 0
        /// The position in `members` of the related module's symbol read last.
        package var member: Int = 0
        /// Whether the symbol being added came from a relationship.
        package var fromEdge: Bool = false
        /// The symbol being formed, and the positions in `chainAtoms` still to apply: `low` through
        /// `position`, from the last to the first.
        package var value: Int = 0
        package var position: Int = 0
        package var low: Int = 0
        /// The entry of the intern table compared last.
        package var probe: Int = 0
        /// The first symbol the module showed twice, or zero.
        package var clash: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case nextModule
        case finish
        case nextLocal
        case nextEdge
        case nextMember
        case qualify
        case intern
        case insert
        // The compiler names the action that ends an algorithm.
        // swiftlint:disable:next identifier_name
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self,
              named: "VisibleSymbols") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                start: .value(SequenceMapping(length: config.moduleCount + 1) { _ in 0 }))

            // Every chain, local list and relationship list is a run in order; every number names what it
            // should. A local symbol has at least one atom; a relationship leads to an earlier module.
            Assume(
                config.atomCount >= 0 && config.moduleCount >= 0
                    && config.chainOffsets.count >= 1 && config.chainOffsets[1] == 0
                    && config.chainOffsets[config.chainOffsets.count] == config.chainAtoms.count
                    && IntRange(1, through: config.chainOffsets.count - 1).allSatisfy { chain in
                        config.chainOffsets[chain] <= config.chainOffsets[chain + 1]
                    }
                    && IntRange(1, through: config.chainAtoms.count).allSatisfy { position in
                        config.chainAtoms[position] >= 1 && config.chainAtoms[position] <= config.atomCount
                    }
                    && config.localOffsets.count == config.moduleCount + 1 && config.localOffsets[1] == 0
                    && config.localOffsets[config.moduleCount + 1] == config.locals.count
                    && config.edgeOffsets.count == config.moduleCount + 1 && config.edgeOffsets[1] == 0
                    && config.edgeOffsets[config.moduleCount + 1] == config.edgeTargets.count
                    && config.edgeChains.count == config.edgeTargets.count
                    && IntRange(1, through: config.moduleCount).allSatisfy { module in
                        config.localOffsets[module] <= config.localOffsets[module + 1]
                            && config.edgeOffsets[module] <= config.edgeOffsets[module + 1]
                            && IntRange(config.edgeOffsets[module] + 1, through: config.edgeOffsets[module + 1])
                                .allSatisfy { edge in config.edgeTargets[edge] >= 1 && config.edgeTargets[edge] < module }
                    }
                    && IntRange(1, through: config.locals.count).allSatisfy { position in
                        config.locals[position] >= 1 && config.locals[position] < config.chainOffsets.count
                            && config.chainOffsets[config.locals[position]]
                                < config.chainOffsets[config.locals[position] + 1]
                    }
                    && IntRange(1, through: config.edgeChains.count).allSatisfy { position in
                        config.edgeChains[position] >= 1 && config.edgeChains[position] < config.chainOffsets.count
                    }
            )

            Algorithm("VisibleSymbols", fairness: .weak) {
                While(Action.nextModule, state.module < config.moduleCount) {
                    state.module += 1
                    state.start[state.module].set(state.members.count)
                    state.local.set(config.localOffsets[state.module])
                    state.edge.set(config.edgeOffsets[state.module])
                    state.fromEdge.set(false)
                    Goto(Action.nextLocal)
                }
                Do(Action.finish) {
                    state.start[config.moduleCount + 1].set(state.members.count)
                    Stop()
                }
                Do(Action.nextLocal) {
                    If(state.local < config.localOffsets[state.module + 1]) {
                        state.local += 1
                        // A step assigns each variable once, as a PlusCal label does.
                        let last = config.chainOffsets[config.locals[state.local] + 1]
                        state.value.set(config.chainAtoms[last])
                        state.position.set(last - 1)
                        state.low.set(config.chainOffsets[config.locals[state.local]] + 1)
                        Goto(Action.qualify)
                    } else: {
                        state.fromEdge.set(true)
                        Goto(Action.nextEdge)
                    }
                }
                Do(Action.nextEdge) {
                    If(state.edge < config.edgeOffsets[state.module + 1]) {
                        state.edge += 1
                        state.member.set(state.start[config.edgeTargets[state.edge]])
                        Goto(Action.nextMember)
                    } else: {
                        Goto(Action.nextModule)
                    }
                }
                Do(Action.nextMember) {
                    If(state.member < state.start[config.edgeTargets[state.edge] + 1]) {
                        state.member += 1
                        state.value.set(state.members[state.member])
                        state.position.set(config.chainOffsets[config.edgeChains[state.edge] + 1])
                        state.low.set(config.chainOffsets[config.edgeChains[state.edge]] + 1)
                        Goto(Action.qualify)
                    } else: {
                        Goto(Action.nextEdge)
                    }
                }
                Do(Action.qualify) {
                    If(state.position < state.low) {
                        Goto(Action.insert)
                    } else: {
                        state.probe.set(0)
                        Goto(Action.intern)
                    }
                }
                Do(Action.intern) {
                    If(state.probe == state.pairAtoms.count) {
                        state.pairAtoms.append(config.chainAtoms[state.position])
                        state.pairSymbols.append(state.value)
                        state.value.set(config.atomCount + state.pairAtoms.count)
                        state.position.set(state.position - 1)
                        Goto(Action.qualify)
                    }.ElseIf(state.pairAtoms[state.probe + 1] == config.chainAtoms[state.position]
                        && state.pairSymbols[state.probe + 1] == state.value) {
                        state.value.set(config.atomCount + state.probe + 1)
                        state.position.set(state.position - 1)
                        Goto(Action.qualify)
                    } else: {
                        state.probe += 1
                        Goto(Action.intern)
                    }
                }
                Do(Action.insert) {
                    If(IntRange(state.start[state.module] + 1, through: state.members.count).contains { position in
                        state.members[position] == state.value
                    }) {
                        state.clash.set(state.value)
                        Goto(Action.finish)
                    }.ElseIf(state.fromEdge) {
                        state.members.append(state.value)
                        Goto(Action.nextMember)
                    } else: {
                        state.members.append(state.value)
                        Goto(Action.nextLocal)
                    }
                }

                Invariant("cursorsStayInRange") {
                    state.start.count == config.moduleCount + 1
                        && state.module >= 0 && state.module <= config.moduleCount
                        && state.pairAtoms.count == state.pairSymbols.count
                        && (state.module == 0
                            || (state.local >= config.localOffsets[state.module]
                                && state.local <= config.localOffsets[state.module + 1]
                                && state.edge >= config.edgeOffsets[state.module]
                                && state.edge <= config.edgeOffsets[state.module + 1]
                                && state.start[state.module] <= state.members.count))
                        && IntRange(1, through: state.module - 1).allSatisfy { module in
                            state.start[module] <= state.start[module + 1]
                        }
                }
                // Each pair is in the table once; it joins an atom to a symbol made before it.
                Invariant("internTableHoldsEachPairOnce") {
                    IntRange(1, through: state.pairAtoms.count).allSatisfy { entry in
                        state.pairAtoms[entry] >= 1 && state.pairAtoms[entry] <= config.atomCount
                            && state.pairSymbols[entry] >= 1 && state.pairSymbols[entry] < config.atomCount + entry
                            && IntRange(1, through: entry - 1).allSatisfy { earlier in
                                state.pairAtoms[earlier] != state.pairAtoms[entry]
                                    || state.pairSymbols[earlier] != state.pairSymbols[entry]
                            }
                    }
                }
                // A module shows each symbol once, and every symbol it shows is a known one.
                Invariant("eachModuleShowsEachSymbolOnce") {
                    IntRange(1, through: state.members.count).allSatisfy { position in
                        state.members[position] >= 1 && state.members[position] <= config.atomCount + state.pairAtoms.count
                    }
                    && IntRange(1, through: state.module - 1).allSatisfy { module in
                        IntRange(state.start[module] + 1, through: state.start[module + 1]).allSatisfy { position in
                            IntRange(state.start[module] + 1, through: position - 1).allSatisfy { earlier in
                                state.members[earlier] != state.members[position]
                            }
                        }
                    }
                    && (state.module == 0
                        || IntRange(state.start[state.module] + 1, through: state.members.count).allSatisfy { position in
                            IntRange(state.start[state.module] + 1, through: position - 1).allSatisfy { earlier in
                                state.members[earlier] != state.members[position]
                            }
                        })
                }
                // A folded module shows at least one symbol for each local symbol; it shows every one-atom local
                // symbol, and every symbol of a module it imports.
                Invariant("aFoldedModuleShowsWhatItDeclaresAndImports") {
                    IntRange(1, through: state.module - 1).allSatisfy { module in
                        state.start[module + 1] - state.start[module]
                            >= config.localOffsets[module + 1] - config.localOffsets[module]
                            && IntRange(config.localOffsets[module] + 1, through: config.localOffsets[module + 1])
                                .allSatisfy { position in
                                    config.chainOffsets[config.locals[position] + 1]
                                        != config.chainOffsets[config.locals[position]] + 1
                                        || IntRange(state.start[module] + 1, through: state.start[module + 1])
                                            .contains { member in
                                                state.members[member]
                                                    == config.chainAtoms[config.chainOffsets[config.locals[position] + 1]]
                                            }
                                }
                            && IntRange(config.edgeOffsets[module] + 1, through: config.edgeOffsets[module + 1])
                                .allSatisfy { edge in
                                    config.chainOffsets[config.edgeChains[edge]]
                                        != config.chainOffsets[config.edgeChains[edge] + 1]
                                        || IntRange(state.start[config.edgeTargets[edge]] + 1,
                                                    through: state.start[config.edgeTargets[edge] + 1])
                                            .allSatisfy { imported in
                                                IntRange(state.start[module] + 1, through: state.start[module + 1])
                                                    .contains { member in state.members[member] == state.members[imported] }
                                            }
                                }
                    }
                }
                // A finished run folded every module, or stopped at a symbol the module already showed.
                Invariant("finishedRunHasTheSymbolsOrTheFirstClash") {
                    !Finished()
                        || (state.clash == 0 && state.module == config.moduleCount
                            && state.start[config.moduleCount + 1] == state.members.count)
                        || (state.clash > 0 && state.module >= 1 && state.clash == state.value
                            && IntRange(state.start[state.module] + 1, through: state.members.count).contains { member in
                                state.members[member] == state.clash
                            })
                }
                Eventually("terminates", Finished())
            }
        }
    }
}

extension VisibleSymbols.Configuration {
    /// Atoms numbered from one up to `atomCount`. `chains[c - 1]` lists the atoms of chain `c`;
    /// `locals[m - 1]` lists the chains of the local symbols of module `m`; `edges[m - 1]` lists the
    /// related module and the namespace chain of each relationship of module `m`.
    package init(atomCount: Int, chains: [[Int]], locals: [[Int]], edges: [[(module: Int, chain: Int)]]) {
        self.init(atomCount: atomCount,
                  chainOffsets: chains.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
                  chainAtoms: Array(chains.joined()),
                  moduleCount: locals.count,
                  localOffsets: locals.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
                  locals: Array(locals.joined()),
                  edgeOffsets: edges.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
                  edgeTargets: edges.flatMap { $0.map(\.module) },
                  edgeChains: edges.flatMap { $0.map(\.chain) })
    }

    /// A step limit no run reaches. A module shows at most its local symbols and the symbols of the
    /// modules it relates to, so the sizes are summed in module order. Each module takes a `nextModule`,
    /// a last `nextLocal` and a last `nextEdge`; each symbol takes a step to read it, a `qualify` and an
    /// `insert`, and each atom it is qualified with takes a `qualify` and an `intern` step for each entry
    /// of the table, which holds at most one entry for each atom of each symbol.
    package var stepBound: Int {
        var sizes = [0]
        for module in 1..<(moduleCount + 1) {
            sizes.append(localOffsets[module] - localOffsets[module - 1]
                + (edgeOffsets[module - 1]..<edgeOffsets[module]).reduce(0) { $0 + sizes[edgeTargets[$1]] })
        }
        let symbols = sizes.reduce(0, +)
        let atoms = chainAtoms.count + 1
        return 3 * moduleCount + edgeTargets.count + symbols * (3 + atoms * (symbols * atoms + 2)) + 6
    }
}
