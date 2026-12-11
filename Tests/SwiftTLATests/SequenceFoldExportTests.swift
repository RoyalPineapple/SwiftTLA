import Foundation
import SwiftTLA
import Testing
@testable import SwiftTLANativeCompiler

/// A Swift `Fold` runs from the last element to the first: `combine(s1, combine(s2, ... combine(sn, base)))`.
/// That is the meaning of CommunityModules' `FoldRight(op, seq, base)` (SequencesExt.tla). The export writes
/// the fold as one call to it, with the author's closure as the `LAMBDA`, and carries the operator's text in
/// the root module so that the meaning does not depend on TLC's class path.
///
/// The expected text in this suite is written by hand from the models it names.
@Suite("Sequence folds export as one FoldRight call")
struct SequenceFoldExportTests {
    /// CommunityModules' FoldRight, with its MapThenFoldSet and Min calls written out.
    static let foldRight = """
        LOCAL FoldRight(op(_, _), seq, base) ==
            LET RECURSIVE iter(_)
                iter(s) == IF s = {} THEN base
                           ELSE LET x == CHOOSE m \\in s : \\A n \\in s : m <= n
                                IN op(seq[x], iter(s \\ {x}))
            IN iter(DOMAIN seq)
        """

    static let model = """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        enum SequenceFoldModel {
            struct State {
                var values: [Int] = [1, 2, 3]
                var total: Int = 0
            }
            enum Action: String, CaseIterable, Sendable { case fold }
            static var spec: TLASpec {
                #spec(State.self, actions: Action.self) { state in
                    Do(Action.fold) {
                        Assign(state.total, to: Fold(state.values.expr, startingWith: 10) { item, total in item - total })
                    }
                }
            }
        }
        """

    static func occurrences(of text: String, in source: String) -> Int {
        source.components(separatedBy: text).count - 1
    }

    static func port(_ path: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Ports/Sources/UpstreamPorts/\(path)")
    }

    static func configuration(_ entries: [(String, TLAValue)]) throws -> TLAStateProjection {
        try TLAStateProjection(validating: entries.map { name, value in
            .init(token: try #require(TLAStateProjection.Token(validating: name)), value: value)
        })
    }

    @Test("a sequence fold is one FoldRight call with the closure, the sequence, then the base")
    func sequenceFold() throws {
        let tla = try CompiledModel(source: Self.model, declarationNamed: "SequenceFoldModel").render().tlaBundle.tla
        #expect(tla.contains("FoldRight(LAMBDA item, total_1 : (item - total_1), values, 10)"))
        #expect(Self.occurrences(of: Self.foldRight, in: tla) == 1)
        for expansion in ["foldSuffix", "foldCombine", "foldSequence", "foldBase"] {
            #expect(!tla.contains(expansion))
        }
    }

    @Test("the FoldRight definition takes names that the module does not declare")
    func definitionAvoidsDeclaredNames() throws {
        let source = Self.model
            .replacingOccurrences(of: "var values: [Int] = [1, 2, 3]", with: "var seq: [Int] = [1, 2, 3]\n        var op: Int = 0")
            .replacingOccurrences(of: "state.values.expr", with: "state.seq.expr")
        let tla = try CompiledModel(source: source, declarationNamed: "SequenceFoldModel").render().tlaBundle.tla
        #expect(tla.contains("VARIABLES seq, op, total\n"))
        #expect(tla.contains("LOCAL FoldRight(op_(_, _), seq_, base) ==\n"))
        #expect(tla.contains("IN op_(seq_[x], iter(s \\ {x}))\n"))
        #expect(tla.contains("IN iter(DOMAIN seq_)\n"))
        #expect(tla.contains("FoldRight(LAMBDA item, total_1 : (item - total_1), seq, 10)"))
    }

    @Test("Tower of Hanoi writes each of its three folds as FoldRight")
    func towerOfHanoi() throws {
        let model = try CompiledModel(contentsOf: Self.port("tower_of_hanoi/TowerOfHanoi.swift"),
            declarationNamed: "TowerOfHanoiModel")
        let tla = try model.render(configuration: Self.configuration([("diskCount", .int(5)), ("pegCount", .int(3))]))
            .tlaBundle.tla
        #expect(tla.contains("FoldRight(LAMBDA factor, total : (factor * total), "))
        #expect(tla.contains("FoldRight(LAMBDA diskBit, total : (diskBit + total), "))
        #expect(tla.contains("FoldRight(LAMBDA tower, total : (tower + total), towers, 0)"))
        // The imported Functions module binds `base`, so the definition's parameter takes another name.
        #expect(Self.occurrences(of: "LOCAL FoldRight(op(_, _), seq, base_) ==\n", in: tla) == 1)
        #expect(!tla.contains("foldSuffix"))
    }

    @Test("Chameneos writes its meeting total as FoldRight")
    func chameneos() throws {
        let model = try CompiledModel(contentsOf: Self.port("Chameneos/Chameneos.swift"), declarationNamed: "ChameneosModel")
        let tla = try model.render(configuration: Self.configuration([
            ("meetingLimit", .int(4)), ("creatureCount", .int(4)),
            ("faded", .constant("Faded")), ("empty", .constant("MeetingPlaceEmpty")),
        ])).tlaBundle.tla
        #expect(tla.contains("FoldRight(LAMBDA count, accumulated : (count + accumulated), "))
        #expect(Self.occurrences(of: "LOCAL FoldRight(op(_, _), seq, base_) ==\n", in: tla) == 1)
        #expect(!tla.contains("foldSuffix"))
    }

    static let refinement = """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        enum TotalTarget {
            struct State { var value: Int = 0 }
            enum Action: String, CaseIterable, Sendable { case advance }
            static var spec: TLASpec {
                #spec(State.self, actions: Action.self, named: "TotalTarget") { state in
                    Do(Action.advance, when: state.value == 0) { Assign(state.value, to: 3) }
                }
            }
        }

        @TLAModel
        enum ListSource {
            struct State { var values: [Int] }
            enum Action: String, CaseIterable, Sendable { case advance }
            static var spec: TLASpec {
                #spec(State.self, actions: Action.self, named: "ListSource") { (scope: SpecificationScope) in
                    let state = State.initially(in: scope, values: .value([]))
                    Do(Action.advance, when: state.values.count == 0) { Assign(state.values, to: [1, 2]) }
                    let abstract = Instance(of: TotalTarget.Machine.self) {}
                    abstract
                    let Total = Refinement(instance: abstract) {
                        Map(\\.value, from: Fold(state.values.expr, startingWith: 0) { item, total in item + total })
                    }
                    Total
                }
            }
        }
        """

    @Test("a fold that only a refinement mapping writes calls the root module's FoldRight")
    func foldInRefinementMapping() throws {
        let target = try CompiledModel(source: Self.refinement, declarationNamed: "TotalTarget")
        let source = try CompiledModel(source: Self.refinement, declarationNamed: "ListSource")
        let tla = try source.render(linking: [target]).tlaBundle.tla
        #expect(tla.contains("abstract == INSTANCE TotalTarget WITH value <- (FoldRight(LAMBDA item, total : (item + total), values, 0))\n"))
        #expect(Self.occurrences(of: "LOCAL FoldRight(op(_, _), seq, base) ==\n", in: tla) == 1)
    }
}
