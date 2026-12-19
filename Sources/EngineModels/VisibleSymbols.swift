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
@Fair
@TLAModel
package struct VisibleSymbols {
    package enum Location: String, CaseIterable, Sendable {
        case nextModule, finish, nextLocal, nextEdge, nextMember, qualify, intern, insert
        case done = "Done"
    }

    package let atomCount: Int
    package let chainOffsets: [Int]
    package let chainAtoms: [Int]
    package let moduleCount: Int
    package let localOffsets: [Int]
    package let locals: [Int]
    package let edgeOffsets: [Int]
    package let edgeTargets: [Int]
    package let edgeChains: [Int]

    /// Where each module's visible symbols start in `members`: `start[m] + 1` is the first.
    private(set) package var start: [Int]
    private(set) package var members: [Int] = []
    /// The intern table: entry `k` is the symbol `atomCount + k`, the atom `pairAtoms[k]` joined to the
    /// symbol `pairSymbols[k]`.
    private(set) package var pairAtoms: [Int] = []
    private(set) package var pairSymbols: [Int] = []
    /// The module being folded.
    private(set) package var module: Int = 0
    /// The position in `locals` of the local symbol read last.
    private(set) package var local: Int = 0
    /// The position in `edgeTargets` of the relationship read last.
    private(set) package var edge: Int = 0
    /// The position in `members` of the related module's symbol read last.
    private(set) package var member: Int = 0
    /// Whether the symbol being added came from a relationship.
    private(set) package var fromEdge: Bool = false
    /// The symbol being formed, and the positions in `chainAtoms` still to apply: `low` through
    /// `position`, from the last to the first.
    private(set) package var value: Int = 0
    private(set) package var position: Int = 0
    private(set) package var low: Int = 0
    /// The entry of the intern table compared last.
    private(set) package var probe: Int = 0
    /// The first symbol the module showed twice, or zero.
    private(set) package var clash: Int = 0
    private(set) package var pc: Location = .nextModule

    init(atomCount: Int, chainOffsets: [Int], chainAtoms: [Int], moduleCount: Int, localOffsets: [Int], locals: [Int],
         edgeOffsets: [Int], edgeTargets: [Int], edgeChains: [Int]) {
        self.atomCount = atomCount
        self.chainOffsets = chainOffsets
        self.chainAtoms = chainAtoms
        self.moduleCount = moduleCount
        self.localOffsets = localOffsets
        self.locals = locals
        self.edgeOffsets = edgeOffsets
        self.edgeTargets = edgeTargets
        self.edgeChains = edgeChains
        start = Array(repeating: 0, count: moduleCount + 1)
    }

    // Every chain, local list and relationship list is a run in order; every number names what it
    // should. A local symbol has at least one atom; a relationship leads to an earlier module.
    @Assumption var validConfiguration: Bool {
        atomCount >= 0 && moduleCount >= 0
            && chainOffsets.count >= 1 && chainOffsets[0] == 0
            && chainOffsets[chainOffsets.count - 1] == chainAtoms.count
            && (1..<chainOffsets.count).allSatisfy { chain in
                chainOffsets[chain - 1] <= chainOffsets[chain]
            }
            && (0..<chainAtoms.count).allSatisfy { position in
                chainAtoms[position] >= 1 && chainAtoms[position] <= atomCount
            }
            && localOffsets.count == moduleCount + 1 && localOffsets[0] == 0
            && localOffsets[moduleCount] == locals.count
            && edgeOffsets.count == moduleCount + 1 && edgeOffsets[0] == 0
            && edgeOffsets[moduleCount] == edgeTargets.count
            && edgeChains.count == edgeTargets.count
            && (0..<moduleCount).allSatisfy { module in
                localOffsets[module] <= localOffsets[(module + 1)]
                    && edgeOffsets[module] <= edgeOffsets[(module + 1)]
                    && (edgeOffsets[module]..<edgeOffsets[(module + 1)])
                        .allSatisfy { edge in edgeTargets[edge] >= 1 && edgeTargets[edge] < (module + 1) }
            }
            && (0..<locals.count).allSatisfy { position in
                locals[position] >= 1 && locals[position] < chainOffsets.count
                    && chainOffsets[locals[position] - 1]
                        < chainOffsets[locals[position]]
            }
            && (0..<edgeChains.count).allSatisfy { position in
                edgeChains[position] >= 1 && edgeChains[position] < chainOffsets.count
            }
    }

    @Action mutating func nextModule() throws {
        try #when(pc == .nextModule)
        if module < moduleCount {
            module += 1
            start[module - 1] = members.count
            local = localOffsets[module - 1]
            edge = edgeOffsets[module - 1]
            fromEdge = false
            pc = .nextLocal
        } else {
            pc = .finish
        }
    }

    @Action mutating func finish() throws {
        try #when(pc == .finish)
        start[moduleCount] = members.count
        pc = .done
    }

    /// Symbol `symbol` with the atoms at positions `from` up to `end` of `chainAtoms` taken off the front, first atom
    /// first, or zero when it is not qualified by them.
    func stripped(_ symbol: Int, from: Int, end: Int) -> Int {
        from == end ? symbol
            : (symbol > atomCount && pairAtoms[symbol - atomCount - 1] == chainAtoms[from]
                ? stripped(pairSymbols[symbol - atomCount - 1], from: from + 1, end: end) : 0)
    }

    /// How many symbols the related modules of `folded` show, counting its relationships from position `edge` on.
    func importedCount(_ folded: Int, from edge: Int) -> Int {
        edge == edgeOffsets[folded] ? 0
            : start[edgeTargets[edge]] - start[edgeTargets[edge] - 1] + importedCount(folded, from: edge + 1)
    }

    @Action mutating func nextLocal() throws {
        try #when(pc == .nextLocal)
        if local < localOffsets[module] {
            local += 1
            // A step assigns each variable once, as a PlusCal label does.
            let last = chainOffsets[locals[local - 1]]
            value = chainAtoms[last - 1]
            position = last - 1
            low = chainOffsets[locals[local - 1] - 1] + 1
            pc = .qualify
        } else {
            fromEdge = true
            pc = .nextEdge
        }
    }

    @Action mutating func nextEdge() throws {
        try #when(pc == .nextEdge)
        if edge < edgeOffsets[module] {
            edge += 1
            member = start[edgeTargets[edge - 1] - 1]
            pc = .nextMember
        } else {
            pc = .nextModule
        }
    }

    @Action mutating func nextMember() throws {
        try #when(pc == .nextMember)
        if member < start[edgeTargets[edge - 1]] {
            member += 1
            value = members[member - 1]
            position = chainOffsets[edgeChains[edge - 1]]
            low = chainOffsets[edgeChains[edge - 1] - 1] + 1
            pc = .qualify
        } else {
            pc = .nextEdge
        }
    }

    @Action mutating func qualify() throws {
        try #when(pc == .qualify)
        if position < low {
            pc = .insert
        } else {
            probe = 0
            pc = .intern
        }
    }

    @Action mutating func intern() throws {
        try #when(pc == .intern)
        if probe == pairAtoms.count {
            pairAtoms.append(chainAtoms[position - 1])
            pairSymbols.append(value)
            value = atomCount + pairAtoms.count
            position -= 1
            pc = .qualify
        } else if pairAtoms[probe] == chainAtoms[position - 1]
            && pairSymbols[probe] == value {
            value = atomCount + probe + 1
            position -= 1
            pc = .qualify
        } else {
            probe += 1
            pc = .intern
        }
    }

    @Action mutating func insert() throws {
        try #when(pc == .insert)
        if (start[module - 1]..<members.count).contains(where: { position in
            members[position] == value
        }) {
            clash = value
            pc = .finish
        } else if fromEdge {
            members.append(value)
            pc = .nextMember
        } else {
            members.append(value)
            pc = .nextLocal
        }
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws {
        try #when(pc == .done)
    }

    @Invariant var cursorsStayInRange: Bool {
        start.count == moduleCount + 1
            && module >= 0 && module <= moduleCount
            && pairAtoms.count == pairSymbols.count
            && (module == 0
                || (local >= localOffsets[module - 1]
                    && local <= localOffsets[module]
                    && edge >= edgeOffsets[module - 1]
                    && edge <= edgeOffsets[module]
                    && start[module - 1] <= members.count))
            && (1..<(1 < module ? module : 1)).allSatisfy { module in
                start[module - 1] <= start[module]
            }
    }

    // Each pair is in the table once; it joins an atom to a symbol made before it.
    @Invariant var internTableHoldsEachPairOnce: Bool {
        (0..<pairAtoms.count).allSatisfy { entry in
            pairAtoms[entry] >= 1 && pairAtoms[entry] <= atomCount
                && pairSymbols[entry] >= 1 && pairSymbols[entry] < atomCount + (entry + 1)
                && (1..<(entry + 1)).allSatisfy { earlier in
                    pairAtoms[earlier - 1] != pairAtoms[entry]
                        || pairSymbols[earlier - 1] != pairSymbols[entry]
                }
        }
    }

    // A module shows each symbol once, and every symbol it shows is a known one.
    @Invariant var eachModuleShowsEachSymbolOnce: Bool {
        (0..<members.count).allSatisfy { position in
            members[position] >= 1 && members[position] <= atomCount + pairAtoms.count
        }
        && (1..<(1 < module ? module : 1)).allSatisfy { module in
            (start[module - 1]..<start[module]).allSatisfy { position in
                (start[module - 1] + 1..<(position + 1)).allSatisfy { earlier in
                    members[earlier - 1] != members[position]
                }
            }
        }
        && (module == 0
            || (start[module - 1]..<members.count).allSatisfy { position in
                (start[module - 1] + 1..<(position + 1)).allSatisfy { earlier in
                    members[earlier - 1] != members[position]
                }
            })
    }

    // A folded module shows at least one symbol for each local symbol; it shows every one-atom local
    // symbol, and every symbol of a module it imports.
    @TLAName("aFoldedModuleShowsWhatItDeclaresAndImports") @Invariant var foldedModuleShowsLocalsAndImports: Bool {
        (1..<(1 < module ? module : 1)).allSatisfy { module in
            start[module] - start[module - 1]
                >= localOffsets[module] - localOffsets[module - 1]
                && (localOffsets[module - 1]..<localOffsets[module])
                    .allSatisfy { position in
                        chainOffsets[locals[position]]
                            != chainOffsets[locals[position] - 1] + 1
                            || (start[module - 1]..<start[module])
                                .contains { member in
                                    members[member]
                                        == chainAtoms[chainOffsets[locals[position]] - 1]
                                }
                    }
                && (edgeOffsets[module - 1]..<edgeOffsets[module])
                    .allSatisfy { edge in
                        chainOffsets[edgeChains[edge] - 1]
                            != chainOffsets[edgeChains[edge]]
                            || (start[edgeTargets[edge] - 1]..<start[edgeTargets[edge]])
                                .allSatisfy { imported in
                                    (start[module - 1]..<start[module])
                                        .contains { member in members[member] == members[imported] }
                                }
                    }
        }
    }

    // A finished run folded every module, or stopped at a symbol the module already showed.
    @Invariant var finishedRunHasTheSymbolsOrTheFirstClash: Bool {
        pc != .done
            || (clash == 0 && module == moduleCount
                && start[moduleCount] == members.count)
            || (clash > 0 && module >= 1 && clash == value
                && (start[module - 1]..<members.count).contains { member in
                    members[member] == clash
                })
    }

    // A folded module shows exactly what it declares and what it relates to: each local symbol, with its name's
    // namespaces, each symbol of each related module, qualified by the relationship's namespace, and nothing else.
    // Its symbols are distinct (above), so showing each of them and having as many as they number means no more.
    @TLAName("foldedModuleShowsExactlyItsLocalsAndRelatedSymbols") @Invariant var foldedModuleShowsExactly: Bool {
        (1..<(1 < module ? module : 1)).allSatisfy { folded in
            let showsLocals = (localOffsets[folded - 1]..<localOffsets[folded]).allSatisfy { position in
                let last = chainOffsets[locals[position]] - 1
                return (start[folded - 1]..<start[folded]).contains { member in
                    stripped(members[member], from: chainOffsets[locals[position] - 1], end: last) == chainAtoms[last]
                }
            }
            let showsRelated = (edgeOffsets[folded - 1]..<edgeOffsets[folded]).allSatisfy { edge in
                (start[edgeTargets[edge] - 1]..<start[edgeTargets[edge]]).allSatisfy { imported in
                    (start[folded - 1]..<start[folded]).contains { member in
                        stripped(members[member], from: chainOffsets[edgeChains[edge] - 1],
                                 end: chainOffsets[edgeChains[edge]]) == members[imported]
                    }
                }
            }
            let showsNoMore = start[folded] - start[folded - 1]
                == localOffsets[folded] - localOffsets[folded - 1] + importedCount(folded, from: edgeOffsets[folded - 1])
            return showsLocals && showsRelated && showsNoMore
        }
    }

    @Temporal var terminates: TemporalProperty { .eventually(pc == .done) }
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
