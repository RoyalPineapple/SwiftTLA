import Foundation
@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

private typealias Scope = ModuleLinker.SymbolScope

/// The configuration the product builds for `scopes`, for a checked run.
private func violation(_ scopes: [Scope]) throws -> String? {
    let report = try CheckRequest<VisibleSymbols>(
        "symbols", configuration: ModuleLinker.symbolConfiguration(scopes).configuration,
        checking: Set(VisibleSymbols.Property.allCases)).checkReport(maximumStates: 100_000)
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

struct VisibleSymbolsModelTests {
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
        var machine = try VisibleSymbols.makeMachine(configuration: configuration)
        _ = try machine.runToCompletion(maximumSteps: configuration.stepBound)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        var missingMembers = machine.members
        missingMembers.removeLast()
        var missingStart = machine.start
        missingStart[machine.module] -= 1
        let missingSymbol = try machine.replacing(start: missingStart, members: missingMembers)
        #expect(try missingSymbol.violatedInvariants(checking: [.foldedModuleShowsExactlyItsLocalsAndRelatedSymbols], atLevel: 1)
            == [.foldedModuleShowsExactlyItsLocalsAndRelatedSymbols])

        let clashing = ModuleLinker.symbolConfiguration([
            Scope(locals: ["x"], relationships: []),
            Scope(locals: ["y", "a!x"], relationships: [(1, "a")])
        ]).configuration
        var conflict = try VisibleSymbols.makeMachine(configuration: clashing)
        _ = try conflict.runToCompletion(maximumSteps: clashing.stepBound)
        #expect(try conflict.violatedInvariants(atLevel: 1).isEmpty)
        let wrongClash = try conflict.replacing(fromEdge: false)
        #expect(try wrongClash.violatedInvariants(checking: [.clashIsFirstDuplicate], atLevel: 1)
            == [.clashIsFirstDuplicate])
    }

    @Test("a check rejects a relationship to a later module and a local symbol with no atom")
    func rejectsMalformedConfigurations() throws {
        for configuration in [
            VisibleSymbols.Configuration(atomCount: 1, chains: [[], [1]], locals: [[2], []], edges: [[(2, 1)], []]),
            VisibleSymbols.Configuration(atomCount: 1, chains: [[]], locals: [[1]], edges: [[]])
        ] {
            let scenario = CheckRequest<VisibleSymbols>(
                "malformed", configuration: configuration, checking: Set(VisibleSymbols.Property.allCases))
            #expect(throws: ExplorationError.assumptionViolated) { try scenario.checkReport(maximumStates: 64) }
        }
    }

    @Test("relationship offsets that go back down fail the assumption instead of reading past the targets")
    func refusesOffsetsThatGoBack() throws {
        let configuration = VisibleSymbols.Configuration(atomCount: 0, chainOffsets: [0], chainAtoms: [],
            moduleCount: 2, localOffsets: [0, 0, 0], locals: [], edgeOffsets: [0, 5, 0], edgeTargets: [], edgeChains: [])
        #expect(try !VisibleSymbols.makeMachine(configuration: configuration).assumptionsHold())
    }

    @Test("the step bound stops at Int.max when doubled relationships show more symbols than an Int counts")
    func stepBoundSaturates() {
        let modules = 70
        let configuration = VisibleSymbols.Configuration(atomCount: 1, chains: [[1]],
            locals: [[1]] + Array(repeating: [], count: modules - 1),
            edges: [[]] + (2...modules).map { module in [(module: module - 1, chain: 1), (module: module - 1, chain: 1)] })
        #expect(configuration.stepBound == .max)
    }
}

private extension VisibleSymbols {
    func replacing(start startValue: [Int]? = nil, members membersValue: [Int]? = nil,
        fromEdge fromEdgeValue: Bool? = nil) throws -> Self {
        let altered = Self(atomCount: atomCount, chainOffsets: chainOffsets, chainAtoms: chainAtoms,
            moduleCount: moduleCount, localOffsets: localOffsets, locals: locals, edgeOffsets: edgeOffsets,
            edgeTargets: edgeTargets, edgeChains: edgeChains, start: startValue ?? start,
            members: membersValue ?? members, pairAtoms: pairAtoms, pairSymbols: pairSymbols, module: module,
            local: local, edge: edge, member: member, fromEdge: fromEdgeValue ?? fromEdge, value: value,
            high: high, low: low, clash: clash)
        return try Self._machineForRefinement(altered, carrying: _swiftTLACarried, configuration: configuration)
    }
}
