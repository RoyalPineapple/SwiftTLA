import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

private typealias Scope = ModuleLinker.SymbolScope

/// Where the hand-written fold stopped. For a relationship it names every symbol that clashed: it
/// reported the first in the iteration order of a `Set`, which is not fixed.
private enum WitnessClash: Equatable {
    case local(module: Int, name: String)
    case relationship(module: Int, index: Int, names: Set<String>)
}

/// `ModuleLinker.validateImportedSymbols` before the `VisibleSymbols` machine replaced it, over
/// modules numbered from one in dependency order. Kept here only as the witness.
private func handWrittenClash(_ scopes: [Scope]) -> WitnessClash? {
    var exportedSymbols: [Int: Set<String>] = [:]
    for (offset, scope) in scopes.enumerated() {
        let module = offset + 1
        var symbols = Set(scope.locals)
        var seen: Set<String> = []
        if let duplicate = scope.locals.first(where: { !seen.insert($0).inserted }) {
            return .local(module: module, name: duplicate)
        }
        for (index, relationship) in scope.relationships.enumerated() {
            guard let imported = exportedSymbols[relationship.module] else { continue }
            let visible = relationship.namespace.map { namespace in Set(imported.map { "\(namespace)!\($0)" }) } ?? imported
            let clashes = visible.intersection(symbols)
            if !clashes.isEmpty { return .relationship(module: module, index: index + 1, names: clashes) }
            symbols.formUnion(visible)
        }
        exportedSymbols[module] = symbols
    }
    return nil
}

private func agrees(_ generated: ModuleLinker.SymbolClash?, _ witness: WitnessClash?) -> Bool {
    switch (generated, witness) {
    case (nil, nil):
        return true
    case let (.local(module, name)?, .local(witnessModule, witnessName)?):
        return module == witnessModule && name == witnessName
    case let (.relationship(module, index, name)?, .relationship(witnessModule, witnessIndex, names)?):
        return module == witnessModule && index == witnessIndex && names.contains(name)
    default:
        return false
    }
}

/// The configuration the product builds for `scopes`, for a checked run.
private func violation(_ scopes: [Scope]) throws -> String? {
    let report = try VisibleSymbols.Machine.ValidationScenario.run(
        "symbols", configuration: ModuleLinker.symbolConfiguration(scopes).configuration,
        checking: Set(VisibleSymbols.Machine.Property.allCases)).checkReport(maximumStates: 100_000)
    guard case .exhausted(let reached) = report.outcome else { return report.description }
    return reached.temporalResults[.terminates]?.status == .satisfied ? nil : "the run does not always end"
}

/// Every module list of `count` modules over a few local lists and relationship kinds: a relationship
/// from each module to each earlier one is absent, an import, or an instance with namespace `a` or `b`.
private func allScopes(count: Int) -> [[Scope]] {
    let localLists: [[String]] = [[], ["x"], ["y"], ["a!x"], ["x", "x"], ["x", "y"]]
    let kinds: [String??] = [nil, .some(nil), .some("a"), .some("b")]
    let pairs = (1...max(count, 1)).prefix(count).flatMap { module in (1..<module).map { (module, $0) } }
    var result: [[Scope]] = []
    let localChoices = Int(pow(Double(localLists.count), Double(count)))
    let kindChoices = Int(pow(Double(kinds.count), Double(pairs.count)))
    for localChoice in 0..<localChoices {
        for kindChoice in 0..<kindChoices {
            var kindsOfPairs: [Int] = []
            var rest = kindChoice
            for _ in pairs { kindsOfPairs.append(rest % kinds.count); rest /= kinds.count }
            var restLocals = localChoice
            result.append((1...count).map { module in
                let locals = localLists[restLocals % localLists.count]
                restLocals /= localLists.count
                let relationships = pairs.indices.compactMap { index -> (module: Int, namespace: String?)? in
                    guard pairs[index].0 == module, let kind = kinds[kindsOfPairs[index]] else { return nil }
                    return (pairs[index].1, kind)
                }
                return Scope(locals: locals, relationships: relationships)
            })
        }
    }
    return result
}

/// The generated symbol fold the module closure runs finds the clash the hand-written fold found, at
/// the same module and relationship, and keeps its invariants.
struct VisibleSymbolsModelTests {
    @Test("a run finds the clash the hand-written fold found, on every list of up to three modules", arguments: 1...3)
    func foldsEverySmallModuleList(count: Int) throws {
        for scopes in allScopes(count: count) {
            #expect(agrees(try ModuleLinker.firstSymbolClash(scopes), handWrittenClash(scopes)), "\(scopes)")
        }
    }

    @Test("fixed cases: a local symbol with a namespace clashes with an instance symbol, nested namespaces")
    func foldsFixedCases() throws {
        // `a!x` declared locally and `x` seen through instance `a`.
        #expect(try ModuleLinker.firstSymbolClash([
            Scope(locals: ["x"], relationships: []),
            Scope(locals: ["a!x"], relationships: [(1, "a")])
        ]) == .relationship(module: 2, index: 1, name: "a!x"))
        // Instance `a` of a module that shows `b!x`, against instance `a!b` of a module that shows `x`.
        #expect(try ModuleLinker.firstSymbolClash([
            Scope(locals: ["x"], relationships: []),
            Scope(locals: [], relationships: [(1, "b")]),
            Scope(locals: [], relationships: [(2, "a"), (1, "a!b")])
        ]) == .relationship(module: 3, index: 2, name: "a!b!x"))
        // The same module imported along two paths.
        #expect(try ModuleLinker.firstSymbolClash([
            Scope(locals: ["x"], relationships: []),
            Scope(locals: [], relationships: [(1, nil)]),
            Scope(locals: [], relationships: [(2, nil), (1, nil)])
        ]) == .relationship(module: 3, index: 2, name: "x"))
        #expect(try ModuleLinker.firstSymbolClash([Scope(locals: ["", "!", ""], relationships: [])])
                == .local(module: 1, name: ""))
    }

    @Test("the first colliding import uses relationship order and the imported module's member order")
    func firstImportClashKeepsOrder() throws {
        let scopes = [
            Scope(locals: ["a", "z"], relationships: []),
            Scope(locals: ["z", "a"], relationships: []),
            Scope(locals: ["a", "z"], relationships: [(2, nil), (1, nil)])
        ]
        #expect(try ModuleLinker.firstSymbolClash(scopes) == .relationship(module: 3, index: 1, name: "z"))
    }

    @Test("qualification retains empty atoms and compares Unicode names by Swift string equality")
    func preservesEmptyAndCanonicallyEquivalentAtoms() throws {
        #expect(try ModuleLinker.firstSymbolClash([]) == nil)
        #expect(try ModuleLinker.firstSymbolClash([
            Scope(locals: ["!x!"], relationships: []),
            Scope(locals: ["!!x!"], relationships: [(1, nil), (1, "")])
        ]) == .relationship(module: 2, index: 2, name: "!!x!"))

        #expect(try ModuleLinker.firstSymbolClash([
            Scope(locals: ["cafe\u{301}!x"], relationships: []),
            Scope(locals: ["caf\u{00e9}!x"], relationships: [(1, nil)])
        ]) == .relationship(module: 2, index: 1, name: "caf\u{00e9}!x"))
    }

    @Test("runs agree with the hand-written fold on seeded random module lists")
    func foldsRandomModuleLists() throws {
        var generator = SeededGenerator(state: 0x5_1B01)
        let names = ["x", "y", "z", "a!x", "b!y", "a!b!x"]
        let namespaces: [String?] = [nil, "a", "b", "a!b", "c"]
        for _ in 0..<300 {
            let count = Int.random(in: 1...8, using: &generator)
            let scopes = (1...count).map { module in
                Scope(locals: (0..<Int.random(in: 0...3, using: &generator)).map { _ in names.randomElement(using: &generator)! },
                      relationships: module == 1 ? [] : (0..<Int.random(in: 0...3, using: &generator)).map { _ in
                          (Int.random(in: 1..<module, using: &generator), namespaces.randomElement(using: &generator)!)
                      })
            }
            #expect(agrees(try ModuleLinker.firstSymbolClash(scopes), handWrittenClash(scopes)), "\(scopes)")
        }
    }

    @Test("a check of every list of up to two modules finds no violation and every run ends", arguments: 1...2)
    func checksEverySmallModuleList(count: Int) throws {
        for scopes in allScopes(count: count) {
            let defect = try violation(scopes)
            #expect(defect == nil, "\(scopes): \(defect ?? "")")
        }
    }

    @Test("a check of a sample of three-module lists finds no violation and every run ends")
    func checksSampledModuleLists() throws {
        let all = allScopes(count: 3)
        for index in stride(from: 0, to: all.count, by: 97) {
            let defect = try violation(all[index])
            #expect(defect == nil, "\(all[index]): \(defect ?? "")")
        }
    }

    @Test("claims reject a missing symbol in the final module and the wrong origin of a clash")
    func rejectsCorruptedFold() throws {
        let configuration = ModuleLinker.symbolConfiguration([
            Scope(locals: ["x"], relationships: []),
            Scope(locals: ["y"], relationships: [(1, "a")])
        ]).configuration
        var machine = try VisibleSymbols.Machine.makeMachine(configuration: configuration)
        _ = try machine.runToCompletion(maximumSteps: configuration.stepBound)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        var missing = machine.state
        missing.members.removeLast()
        missing.start[missing.module] -= 1
        let missingSymbol = VisibleSymbols.Machine._machineForRefinement(missing, configuration: configuration)
        #expect(try missingSymbol.violatedInvariants(checking: [.foldedModuleShowsExactlyItsLocalsAndRelatedSymbols], atLevel: 1)
            == [.foldedModuleShowsExactlyItsLocalsAndRelatedSymbols])

        let clashing = ModuleLinker.symbolConfiguration([
            Scope(locals: ["x"], relationships: []),
            Scope(locals: ["y", "a!x"], relationships: [(1, "a")])
        ]).configuration
        var conflict = try VisibleSymbols.Machine.makeMachine(configuration: clashing)
        _ = try conflict.runToCompletion(maximumSteps: clashing.stepBound)
        #expect(try conflict.violatedInvariants(atLevel: 1).isEmpty)
        var wrongOrigin = conflict.state
        wrongOrigin.fromEdge = false
        let wrongClash = VisibleSymbols.Machine._machineForRefinement(wrongOrigin, configuration: clashing)
        #expect(try wrongClash.violatedInvariants(checking: [.clashIsFirstDuplicate], atLevel: 1)
            == [.clashIsFirstDuplicate])
    }

    @Test("a check rejects a relationship to a later module and a local symbol with no atom")
    func rejectsMalformedConfigurations() throws {
        for configuration in [
            VisibleSymbols.Configuration(atomCount: 1, chains: [[], [1]], locals: [[2], []], edges: [[(2, 1)], []]),
            VisibleSymbols.Configuration(atomCount: 1, chains: [[]], locals: [[1]], edges: [[]])
        ] {
            let scenario = VisibleSymbols.Machine.ValidationScenario.run(
                "malformed", configuration: configuration, checking: Set(VisibleSymbols.Machine.Property.allCases))
            #expect(throws: ExplorationError.assumptionViolated) { try scenario.checkReport(maximumStates: 64) }
        }
    }
}
