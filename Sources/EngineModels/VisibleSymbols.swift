import SwiftTLA
import SwiftTLAMacros

/// Collect the visible names of each module, or report the first duplicate.
///
/// ## What makes a name visible
///
/// A module exposes its own declarations and can make another module's declarations visible through relationships such as imports and instances. An import makes the names available without an added prefix. A named relationship qualifies each symbol with its namespace. For example, a symbol `value` from instance `A` becomes `A!value`. Nested names join each part with `!`.
///
/// The caller supplies modules in dependency order, with module IDs starting at 1. Every relationship refers to a module with a smaller ID. So a related module's complete set of visible names is available before the current module needs it.
///
/// ## Integer representation
///
/// The input encodes each name as a chain of atoms, the parts between namespace separators. Atoms have IDs from 1 through `atomCount`. Chain ID `c` gives the range `chainOffsets[c - 1]..<chainOffsets[c]` in the array `chainAtoms`.
///
/// The local chains of module `m` occupy `localOffsets[m - 1]..<localOffsets[m]` in `locals`. Each local chain has at least one atom. The relationships occupy `edgeOffsets[m - 1]..<edgeOffsets[m]` in `edgeTargets` and `edgeChains`. These give the related module ID and the namespace chain, which is empty for an import.
///
/// A visible symbol is itself represented by a number. An atom uses its own ID. A qualified symbol `a!s` uses ID `atomCount + k`, where the one-based intern table entry `k` records the pair (atom `a`, symbol `s`). Interning means that the first occurrence of a pair creates an ID and every subsequent occurrence of that same pair uses it. Thus equal names have equal symbol IDs. `qualify` applies a chain from its last atom to its first.
///
/// ## How names are collected
///
/// The process folds the modules in dependency order. For each module, `nextSymbol` reads its local symbols, then the visible symbols of each related module in relationship order. `qualify` turns the symbol read into its symbol ID one atom at a time: for a local symbol the atoms of its chain before the last, for a related one the relationship's namespace. `insert` then adds it to the module. Statements within a step run sequentially, so each statement sees the earlier updates from that step.
///
/// The first time a visible symbol is encountered twice in the current module, the process stops. `clash` identifies that symbol. `module`, `fromEdge`, and `edge` or `local` identify the source of the duplicate. On success, the symbols of module `m` appear in `members[start[m - 1]..<start[m]]`, in insertion order.
///
/// The invariants check valid cursor positions, unique interned pairs, and unique visible symbols within each module. They require a recorded clash to be the first duplicate in the traversal. The finished run has collected the symbols or identified this clash. `terminates` checks that the traversal ends: the process is weakly fair, and every loop reads a finite input.
///
/// It replaces `ModuleLinker.validateImportedSymbols`. Each line of that code maps to a step:
///
///     for entry in entries {                                  -> `nextModule`
///         var symbols = Set(recursiveFuncs + definitions)     -> `nextSymbol`, `qualify`, `insert`
///         if let duplicate = firstDuplicate(in: localSymbols) -> `insert` meets a local twice
///         for edge in importsByModule[entry.module.name] {    -> `nextSymbol` moves to the next relationship
///             imported.map { "\(namespace)!\($0)" }           -> `nextSymbol`, then `qualify` once an atom
///             instanceSymbols.first(where: symbols.contains)  -> `insert`; the clash is `clash`
///             symbols.formUnion(...)                          -> `insert`: `members.append`
///         exportedSymbols[entry.module.name] = symbols        -> `nextModule`: `start`
///
/// The hand-written code reported the first clashing symbol in the iteration order of a `Set`, which
/// is not fixed; this one reports the first in the order the related module added its symbols.
@TLAModel
package struct VisibleSymbols {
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
    /// Whether the symbol being added came from a relationship: the module has read all its local symbols and
    /// turned to its relationships. No step reads it; the linker reports where a clash came from with it.
    private(set) package var fromEdge: Bool = false
    /// The symbol being formed, and the positions in `chainAtoms` still to apply: `low` through
    /// `high`, from the last to the first.
    private(set) package var value: Int = 0
    private(set) package var high: Int = 0
    private(set) package var low: Int = 0
    /// The first symbol the module showed twice, or zero.
    private(set) package var clash: Int = 0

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
        let shape: Bool = atomCount >= 0 && moduleCount >= 0
            && chainOffsets.count >= 1 && chainOffsets[0] == 0
            && chainOffsets[chainOffsets.count - 1] == chainAtoms.count
        let orderedChains: Bool = shape && (1..<chainOffsets.count).allSatisfy { chain in
            chainOffsets[chain - 1] <= chainOffsets[chain]
        }
        let atomsInRange: Bool = orderedChains && (0..<chainAtoms.count).allSatisfy { atom in
            chainAtoms[atom] >= 1 && chainAtoms[atom] <= atomCount
        }
        let localShape: Bool = atomsInRange && localOffsets.count == moduleCount + 1 && localOffsets[0] == 0
            && localOffsets[moduleCount] == locals.count
        let edgeShape: Bool = localShape && edgeOffsets.count == moduleCount + 1 && edgeOffsets[0] == 0
            && edgeOffsets[moduleCount] == edgeTargets.count && edgeChains.count == edgeTargets.count
        let orderedModules: Bool = edgeShape && (0..<moduleCount).allSatisfy { module in
            localOffsets[module] <= localOffsets[(module + 1)]
                && edgeOffsets[module] <= edgeOffsets[(module + 1)]
        }
        let earlierModules: Bool = orderedModules && (0..<moduleCount).allSatisfy { module in
            (edgeOffsets[module]..<edgeOffsets[(module + 1)])
                .allSatisfy { edge in edgeTargets[edge] >= 1 && edgeTargets[edge] < (module + 1) }
        }
        let nonemptyLocals: Bool = earlierModules && (0..<locals.count).allSatisfy { slot in
            let chain: Int = locals[slot]
            return chain >= 1 && chain < chainOffsets.count
                && chainOffsets[chain - 1] < chainOffsets[chain]
        }
        return nonemptyLocals && (0..<edgeChains.count).allSatisfy { relationship in
            edgeChains[relationship] >= 1 && edgeChains[relationship] < chainOffsets.count
        }
    }

    /// Folds each module in order: its local symbols, then the symbols of each module it relates to.
    /// Stops at the first symbol a module shows twice.
    @Process private static func run() async throws {
        while try await nextModule() {
            while try await nextSymbol() {
                while try await qualify() {}
                guard try await insert() else { return }
            }
        }
    }

    /// Starts the next module. False when every module is folded; it closes `start`.
    @Step private mutating func nextModule() -> Bool {
        if module < moduleCount {
            module += 1
            start[module - 1] = members.count
            local = localOffsets[module - 1]
            edge = edgeOffsets[module - 1]
            fromEdge = false
            return true
        }
        start[moduleCount] = members.count
        return false
    }

    /// Symbol `symbol` with the atoms at positions `from` up to `end` of `chainAtoms` taken off the front, first atom
    /// first, or zero when it is not qualified by them.
    func stripped(_ symbol: Int, from: Int, end: Int) -> Int {
        from == end ? symbol
            : (symbol > atomCount && pairAtoms[symbol - atomCount - 1] == chainAtoms[from]
                ? stripped(pairSymbols[symbol - atomCount - 1], from: from + 1, end: end) : 0)
    }

    /// How many symbols the relationships of `folded` before position `edge` contribute, in order.
    func importedCount(_ folded: Int, before edge: Int) -> Int {
        edge == edgeOffsets[folded - 1] ? 0
            : importedCount(folded, before: edge - 1) + start[edgeTargets[edge - 1]]
                - start[edgeTargets[edge - 1] - 1]
    }

    func matchesLocal(_ symbol: Int, at slot: Int) -> Bool {
        let last = chainOffsets[locals[slot]] - 1
        return stripped(symbol, from: chainOffsets[locals[slot] - 1], end: last) == chainAtoms[last]
    }

    func matchesImport(_ symbol: Int, edge: Int, at imported: Int) -> Bool {
        stripped(symbol, from: chainOffsets[edgeChains[edge] - 1], end: chainOffsets[edgeChains[edge]])
            == members[imported]
    }

    /// The position in `edgeTargets` of the module's first relationship after position `edge` whose module shows
    /// a symbol, or one past its last relationship.
    func nextRelationship(after edge: Int) -> Int {
        edge == edgeOffsets[module] || start[edgeTargets[edge]] > start[edgeTargets[edge] - 1] ? edge + 1
            : nextRelationship(after: edge + 1)
    }

    /// The first entry of the intern table from `pair` on that joins `atom` to `symbol`, or the table's size when
    /// there is none.
    func entry(joining atom: Int, to symbol: Int, from pair: Int) -> Int {
        pair == pairAtoms.count || (pairAtoms[pair] == atom && pairSymbols[pair] == symbol) ? pair
            : entry(joining: atom, to: symbol, from: pair + 1)
    }

    /// Reads the module's next symbol: its next local symbol, and once those are read, the next symbol of the
    /// module it relates to, moving on to its next relationship whose module shows a symbol. False when none is
    /// left. The atoms still to qualify the symbol with are `low` through `high`.
    @Step private mutating func nextSymbol() -> Bool {
        if local < localOffsets[module] {
            local += 1
            let last = chainOffsets[locals[local - 1]]
            value = chainAtoms[last - 1]
            high = last - 1
            low = chainOffsets[locals[local - 1] - 1] + 1
            return true
        }
        if edge == edgeOffsets[module - 1] || member == start[edgeTargets[edge - 1]] {
            let next = nextRelationship(after: edge)
            if next > edgeOffsets[module] {
                return false
            }
            edge = next
            member = start[edgeTargets[edge - 1] - 1]
            fromEdge = true
        }
        member += 1
        value = members[member - 1]
        high = chainOffsets[edgeChains[edge - 1]]
        low = chainOffsets[edgeChains[edge - 1] - 1] + 1
        return true
    }

    /// Qualifies the symbol with its next atom, from the last to the first: the symbol becomes the intern table's
    /// entry for the pair, added after the last entry if the pair is new. False when no atom is left.
    @Step private mutating func qualify() -> Bool {
        if high < low {
            return false
        }
        let found = entry(joining: chainAtoms[high - 1], to: value, from: 0)
        if found == pairAtoms.count {
            pairAtoms.append(chainAtoms[high - 1])
            pairSymbols.append(value)
        }
        value = atomCount + found + 1
        high -= 1
        return true
    }

    /// Adds the symbol to the module. False when the module shows it already: that symbol is the clash.
    @Step private mutating func insert() -> Bool {
        if (start[module - 1]..<members.count).contains(where: { shown in members[shown] == value }) {
            clash = value
            return false
        }
        members.append(value)
        return true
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
                    && fromEdge == (edge > edgeOffsets[module - 1])
                    && (!fromEdge || local == localOffsets[module])
                    && start[module - 1] <= members.count))
            && (1..<(1 < module ? module : 1)).allSatisfy { module in
                start[module - 1] <= start[module]
            }
    }

    // Each pair is in the table once; it joins an atom to a symbol made before it.
    @Invariant var internTableHoldsEachPairOnce: Bool {
        (0..<pairAtoms.count).allSatisfy { entry in
            let atom: Int = pairAtoms[entry]
            guard atom >= 1 && atom <= atomCount else { return false }
            let symbol: Int = pairSymbols[entry]
            let earlierSymbol: Bool = symbol >= 1 && symbol < atomCount + (entry + 1)
            return earlierSymbol && (1..<(entry + 1)).allSatisfy { earlier in
                pairAtoms[earlier - 1] != atom || pairSymbols[earlier - 1] != symbol
            }
        }
    }

    // A module shows each symbol once, and every symbol it shows is a known one.
    @Invariant var eachModuleShowsEachSymbolOnce: Bool {
        (0..<members.count).allSatisfy { shown in
            members[shown] >= 1 && members[shown] <= atomCount + pairAtoms.count
        }
        && (1..<(1 < module ? module : 1)).allSatisfy { module in
            (start[module - 1]..<start[module]).allSatisfy { shown in
                (start[module - 1] + 1..<(shown + 1)).allSatisfy { earlier in
                    members[earlier - 1] != members[shown]
                }
            }
        }
        && (module == 0
            || (start[module - 1]..<members.count).allSatisfy { shown in
                (start[module - 1] + 1..<(shown + 1)).allSatisfy { earlier in
                    members[earlier - 1] != members[shown]
                }
            })
    }

    // Each module's output is the prefix of its locals followed by its qualified imports, in declaration order.
    // Once a module completes, the prefix must be the whole list, including the final module of a successful run.
    @TLAName("foldedModuleShowsExactlyItsLocalsAndRelatedSymbols") @Invariant var foldedModuleShowsExactly: Bool {
        (1..<module + 1).allSatisfy { folded in
            let first = start[folded - 1]
            let end = folded == module ? members.count : start[folded]
            let localCount = localOffsets[folded] - localOffsets[folded - 1]
            let expectedEnd = first + localCount + importedCount(folded, before: edgeOffsets[folded])
            let complete = folded < module || (clash == 0 && (position == .nextModule || position == .finished))
            let showsLocals = (localOffsets[folded - 1]..<localOffsets[folded]).allSatisfy { slot in
                let output = first + slot - localOffsets[folded - 1]
                return output >= end || matchesLocal(members[output], at: slot)
            }
            let showsRelated = (edgeOffsets[folded - 1]..<edgeOffsets[folded]).allSatisfy { relationship in
                let relatedFirst = start[edgeTargets[relationship] - 1]
                let outputFirst = first + localCount + importedCount(folded, before: relationship)
                return (relatedFirst..<start[edgeTargets[relationship]]).allSatisfy { imported in
                    let output = outputFirst + imported - relatedFirst
                    return output >= end || matchesImport(members[output], edge: relationship, at: imported)
                }
            }
            return showsLocals && showsRelated && end <= expectedEnd && (!complete || end == expectedEnd)
        }
    }

    // A clash is the next symbol in that ordered list and appears in its already emitted, distinct prefix.
    // The local or relationship cursor identifies the origin of the clash reported by the runtime.
    @Invariant var clashIsFirstDuplicate: Bool {
        clash == 0 || (module >= 1 && clash == value
            && (start[module - 1]..<members.count).contains { shown in members[shown] == clash }
            && (fromEdge ? isNextImportedClash : isNextLocalClash))
    }

    var isNextLocalClash: Bool {
        local > localOffsets[module - 1] && local <= localOffsets[module]
            && members.count == start[module - 1] + local - localOffsets[module - 1] - 1
            && matchesLocal(clash, at: local - 1)
    }

    var isNextImportedClash: Bool {
        edge > edgeOffsets[module - 1] && edge <= edgeOffsets[module]
            && member > start[edgeTargets[edge - 1] - 1] && member <= start[edgeTargets[edge - 1]]
            && members.count == start[module - 1] + localOffsets[module] - localOffsets[module - 1]
                + importedCount(module, before: edge - 1) + member - start[edgeTargets[edge - 1] - 1] - 1
            && matchesImport(clash, edge: edge - 1, at: member - 1)
    }

    @Invariant var finishedRunHasTheSymbolsOrTheFirstClash: Bool {
        position != .finished || (clash == 0 && module == moduleCount && start[moduleCount] == members.count) || clash > 0
    }

    @Temporal var terminates: TemporalProperty { .eventually(position == .finished) }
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
    /// modules it relates to, so the sizes are summed in module order. Each module takes a `nextModule` and a
    /// last `nextSymbol`, and one more `nextModule` ends the fold. Each symbol takes a `nextSymbol`, a `qualify`
    /// for each atom it is qualified with, which is at most every atom of every chain, a last `qualify` and an
    /// `insert`.
    /// The sums stop at `Int.max`: modules that relate to the same module more than once can show more
    /// symbols than an `Int` counts, and a run that large never ends within the bound anyway.
    package var stepBound: Int {
        func add(_ left: Int, _ right: Int) -> Int {
            let (sum, overflow) = left.addingReportingOverflow(right)
            return overflow ? .max : sum
        }
        func multiply(_ left: Int, _ right: Int) -> Int {
            let (product, overflow) = left.multipliedReportingOverflow(by: right)
            return overflow ? .max : product
        }
        var sizes = [0]
        for module in 1..<(moduleCount + 1) {
            sizes.append((edgeOffsets[module - 1]..<edgeOffsets[module])
                .reduce(localOffsets[module] - localOffsets[module - 1]) { add($0, sizes[edgeTargets[$1]]) })
        }
        let symbols = sizes.reduce(0, add)
        return add(add(2 * moduleCount, multiply(symbols, chainAtoms.count + 3)), 2)
    }
}
