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
/// For each module in dependency order, `nextLocal` examines the local symbols and `nextEdge` and `nextMember` examine all visible symbols of each related module. The model qualifies a related symbol with the relationship's namespace and then `insert` attempts to add it. Statements within an action run sequentially, so each statement sees the earlier updates from that action.
///
/// The first time a visible symbol is encountered twice in the current module, the machine stops. `clash` identifies that symbol. `module`, `fromEdge`, and `edge` or `local` identify the source of the duplicate. On success, the symbols of module `m` appear in `members[start[m - 1]..<start[m]]`, in insertion order.
///
/// The invariants check valid cursor positions, unique interned pairs, and unique visible symbols within each module. They require a recorded clash to be the first duplicate in the traversal. The finished run has collected the symbols or identified this clash. `terminates` checks that the finite traversal eventually ends under the model's fairness assumption.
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

    /// How many symbols the relationships of `folded` before position `edge` contribute, in order.
    func importedCount(_ folded: Int, before edge: Int) -> Int {
        edge == edgeOffsets[folded - 1] ? 0
            : importedCount(folded, before: edge - 1) + start[edgeTargets[edge - 1]]
                - start[edgeTargets[edge - 1] - 1]
    }

    func matchesLocal(_ symbol: Int, at position: Int) -> Bool {
        let last = chainOffsets[locals[position]] - 1
        return stripped(symbol, from: chainOffsets[locals[position] - 1], end: last) == chainAtoms[last]
    }

    func matchesImport(_ symbol: Int, edge: Int, at imported: Int) -> Bool {
        stripped(symbol, from: chainOffsets[edgeChains[edge] - 1], end: chainOffsets[edgeChains[edge]])
            == members[imported]
    }

    @Action mutating func nextLocal() throws {
        try #when(pc == .nextLocal)
        if local < localOffsets[module] {
            local += 1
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

    // Each module's output is the prefix of its locals followed by its qualified imports, in declaration order.
    // Once a module completes, the prefix must be the whole list, including the final module of a successful run.
    @TLAName("foldedModuleShowsExactlyItsLocalsAndRelatedSymbols") @Invariant var foldedModuleShowsExactly: Bool {
        (1..<module + 1).allSatisfy { folded in
            let first = start[folded - 1]
            let end = folded == module ? members.count : start[folded]
            let localCount = localOffsets[folded] - localOffsets[folded - 1]
            let expectedEnd = first + localCount + importedCount(folded, before: edgeOffsets[folded])
            let complete = folded < module || (clash == 0 && (pc == .nextModule || pc == .finish || pc == .done))
            let showsLocals = (localOffsets[folded - 1]..<localOffsets[folded]).allSatisfy { position in
                let output = first + position - localOffsets[folded - 1]
                return output >= end || matchesLocal(members[output], at: position)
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
            && (start[module - 1]..<members.count).contains { position in members[position] == clash }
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
        pc != .done || (clash == 0 && module == moduleCount && start[moduleCount] == members.count) || clash > 0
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
