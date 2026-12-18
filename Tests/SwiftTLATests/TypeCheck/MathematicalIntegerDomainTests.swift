import SwiftTLACompilerSupport
import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion

struct MathematicalIntegerDomainTests {
    @Test("a finite graph configuration checks every vertex in each set without enumerating Int")
    func sequenceOfIntegerSetsMembership() throws {
        let domain = StateExpr.sequenceSet(.powerSet(.integerSet))
        let empty: TLAValue = .set([])
        let vertices: TLAValue = .set([.int(.min), .int(.max)])
        #expect(try compiledValue(.in(.value(.tuple([vertices, empty])), domain)) == .bool(true))
        #expect(try compiledValue(.in(.value(.tuple([vertices, .set([.bool(false)])])), domain)) == .bool(false))
        #expect(try compiledValue(.in(.value(.set([vertices])), domain)) == .bool(false))
    }

    @Test("Integer domains retain mathematical Int without machine-bound substitutions")
    func configurationExecutionAndExport() throws {
        for values: Set<Int> in [[], [-7, 42], [Int.min, Int.max]] {
            let configuration = MathematicalIntegerDomainModel.Configuration(Values: values)
            let input = values.sorted()
            var machine = try MathematicalIntegerDomainModel.Machine.makeMachine(
                .init(value: Int.min, copy: Int.min + 1, sequence: input), configuration: configuration)
            try machine.send(.increment)
            #expect(machine.state.value == Int.min + 1)
            #expect(machine.state.copy == Int.min + 1)
            #expect(machine.state.sequence == input)
            for value in [Int.min, 0, Int.max - 1] {
                let state = MathematicalIntegerDomainModel.State(value: value, copy: value + 1, sequence: input)
                #expect(try MathematicalIntegerDomainModel.Machine.makeMachine(state,
                    configuration: configuration).state == state)
            }
            #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])) {
                try MathematicalIntegerDomainModel.Machine.makeMachine(
                    .init(value: Int.max, copy: Int.max, sequence: input), configuration: configuration)
            }
            #expect(throws: NativeMachineEvaluationError.nonEnumerableIntegerDomain) {
                try MathematicalIntegerDomainModel.Machine.initialMachines(configuration: configuration)
            }
            let bundle = try compiledFixture(MathematicalIntegerDomainModel.self, in: "MathematicalIntegerDomainFixtures.swift").render(configuration: configuration).tlaBundle
            #expect(!bundle.tla.contains("ASSUME Values"))
            #expect(bundle.tla.contains("value \\in Int"))
            #expect(bundle.tla.contains("Seq(Values)"))
            #expect(bundle.tla.contains("Integers"))
            let lines = bundle.tla.components(separatedBy: "\n")
            let start = try #require(lines.firstIndex(of: "Init =="))
            let end = lines[(start + 1)...].firstIndex(of: "") ?? lines.count
            let predicates = lines[(start + 1)..<end].map { String($0.dropFirst(5)) }
            for name in ["value", "copy"] {
                let small = "(\(name) >= \(TLAValue.int(Int(Int32.min)).description) /\\ \(name) <= \(TLAValue.int(Int(Int32.max)).description))"
                let allowed = "\(name) \\in \(TLAValue.int(Int.min).description)..\(TLAValue.int(Int.max).description)"
                let predicate = "(IF \(small) THEN TRUE ELSE \(allowed))"
                #expect(predicates.filter { $0 == predicate }.count == 1,
                    "Declared Int state constraint missing: \(name)")
            }
            #expect(lines.contains { $0.hasPrefix("__SwiftTLAInitialOverflowFailure") },
                "A mathematical domain prefix dropped the dependent initializer failure")
        }
        let unavailableConfiguration = MathematicalIntegerDomainModel.Configuration(Values: [])
        do {
            let result = try MathematicalIntegerDomainModel.Machine.initialOutcomes(configuration: unavailableConfiguration)
            Issue.record("Native non-enumerable Int returned model outcomes: states=\(result.states.count), failure=\(String(describing: result.firstFailure)), initializer=\(String(describing: result.firstFailureInitializerOrdinal))")
        } catch let failure as NativeMachineEvaluationError {
            #expect(failure == .nonEnumerableIntegerDomain)
        }
    }

    @Test("Integer membership and subsets do not enumerate Int")
    func membershipAndEnumeration() throws {
        for value in [Int.min, -1, 0, 1, Int.max] {
            #expect(try evaluateClosed(.in(.int(value), .integerSet)) == .bool(true))
        }
        let values: TLAValue = .set([.int(Int.min), .int(0), .int(Int.max)])
        #expect(try evaluateClosed(.in(.value(values), .powerSet(.integerSet))) == .bool(true))
        let sets = StateExpr.powerSet(.integerSet)
        #expect(try evaluateClosed(.in(.value(.set([values])), .powerSet(sets))) == .bool(true))
        #expect(throws: EvalError.nonEnumerableIntegerDomain) { try evaluateClosed(sets) }
        #expect(try evaluateClosed(.subset(.value(values), .integerSet)) == .bool(true))
        let sorted: TLAValue = .tuple([.int(Int.min), .int(0), .int(Int.max)])
        #expect(try evaluateClosed(.in(.value(sorted), .sequenceSet(.integerSet))) == .bool(true))
        #expect(throws: EvalError.nonEnumerableIntegerDomain) { try evaluateClosed(.integerSet) }
    }
}
