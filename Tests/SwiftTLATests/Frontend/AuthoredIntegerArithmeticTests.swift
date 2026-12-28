import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLACompiler
import ModelRunSupport
import Testing

@Suite struct AuthoredIntegerArithmeticTests {
    @Test("Importing SwiftTLA preserves ordinary Swift integer inference", arguments: [false, true])
    func ordinarySwiftArithmetic(importsSwiftTLA: Bool) throws {
        let source = """
        func arithmetic<Value: SignedInteger>(_ lhs: Value, _ rhs: Value) -> [Value] {
            [lhs + rhs, lhs - rhs, lhs * rhs, lhs / rhs, lhs % rhs, -lhs]
        }

        @main struct Client {
            static func main() {
                let lhs = -7
                let rhs = 3
                let sum = lhs + rhs
                let difference = lhs - rhs
                let product = lhs * rhs
                let quotient = lhs / rhs
                let remainder = lhs % rhs
                let negated = -lhs
                let interval = lhs..<rhs
                let concrete: [Int] = [sum, difference, product, quotient, remainder, negated]
                let bounds: Range<Int> = interval
                print(concrete)
                print(arithmetic(lhs, rhs))
                print(bounds.lowerBound, bounds.upperBound)
            }
        }
        """
        let importLine = importsSwiftTLA ? "import SwiftTLA\n" : "\n"
        let client = try runExternalGeneratedConsumer(importLine + source)
        try #require(client.status == 0, "\(client.output)")
        #expect(client.output == "[-4, -10, -21, -2, -1, 7]\n[-4, -10, -21, -2, -1, 7]\n-7 3\n")
    }

    @Test("Swift division has the same result in raw, typed, state-dependent, and helper expressions")
    func divisionAcrossPlacements() throws {
        let dividend = 5
        let divisor = -2
        let expected = dividend / divisor
        for action: SignedDivisionOutputModel.Action in [.divide, .rawLocal, .stateDivide, .helperDivide] {
            var machine = try SignedDivisionOutputModel.Machine.makeMachine()
            try machine.send(action)
            #expect(machine.state.quotient == expected, "\(action)")
        }
    }

    @Test("Swift remainder has the dividend's sign and accepts either divisor sign")
    func remainderAcrossPlacements() throws {
        let dividend = -5
        let divisor = 2
        let cases: [(SignedModuloOutputModel.Action, Int)] = [
            (.modulo, dividend % divisor),
            (.literalModulo, dividend % divisor),
            (.negativeModulo, 3 % -divisor)
        ]
        for (action, expected) in cases {
            var machine = try SignedModuloOutputModel.Machine.makeMachine()
            try machine.send(action)
            #expect(machine.state.remainder == expected, "\(action)")
        }
    }

    #if os(macOS) || os(Linux)
    @Test("Int.min remainder by minus one in the author's action stops the process")
    func remainderOverflow() async {
        expectTrap(.remainderOverflow, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try SignedModuloOutputModel.Machine.makeMachine()
            guard machine.state.minimum == .min, machine.state.minusOne == -1 else { return }
            try atTrap { try machine.send(.overflowRemainder) }
        })
    }
    #endif

    @Test("Checked Swift quotient and remainder agree with plain Swift across signs and integer limits")
    func signedMachineIntegers() throws {
        let inputs = [Int.min, -7, -1, 0, 1, 7, Int.max]
        for dividend in inputs {
            for divisor in inputs where divisor != 0 && (dividend != .min || divisor != -1) {
                let lhs = StateExpr.int(dividend)
                #expect(try compiledValue(.swiftQuotient(lhs, .int(divisor))) == .int(dividend / divisor))
                #expect(try compiledValue(.swiftRemainder(lhs, .int(divisor))) == .int(dividend % divisor))
            }
        }
    }

    @Test("Swift division failure in the emitted action follows the left-to-right check")
    func formalFirstOperandFailure() throws {
        let turn = try CheckedTurn(machine: SwiftOperandFailureOrderModel.Machine.self, in: "SwiftIntegerArithmeticFixtures.swift")
        #expect(try turn.arithmetic("compute") == [.intAdd, .intDivide, .intDivide])
        let first = "__SwiftIntCanAdd(numerator, \(ConfiguredInt64.literal(1)))"
        let report = try turn.definition(turn.failure("compute"))
        let overflow = "<<\"integerOverflow.addition\", <<numerator, \(ConfiguredInt64.literal(1))>>>>"
        let right = "IF divisor /= \(ConfiguredInt64.literal(0)) THEN"
        #expect(report.contains("IF \(first) THEN \(right)"))
        #expect(report.hasSuffix("ELSE <<\"divisionByZero\", <<divisor>>>> ELSE \(overflow)"), "\(report)")
    }

    @Test("Generated checking exhausts the signed inputs and reaches independently expected outcomes")
    func nativeSignedMatrix() throws {
        typealias Machine = SwiftSignedMatrixModel.Machine
        let scenario = CheckRequest<Machine>("SignedMatrix", checking: Set(Machine.Property.allCases), deadlock: nil)
        let graph = try scenario.explore(maximumStates: 24)
        try #require(graph.safetyViolations.isEmpty)
        try #require(graph.transitions.count == 12)

        let starts = try scenario.initialMachines()
        try #require(starts.count == 6)
        try #require(starts.contains { $0.state.dividend == -7 && $0.state.divisor == 3 })
        for var start in starts {
            let lhs = start.state.dividend
            let rhs = start.state.divisor
            try start.send(.compute)
            if lhs == -7 && rhs == 3 {
                // Formal division rounds down. The authored action uses Swift's truncation toward zero.
                #expect(try _NativeMachineOperations.divide(lhs, rhs) == -3)
                #expect(try _NativeMachineOperations.modulo(lhs, rhs) == 2)
                #expect(start.state.quotient == -2)
                #expect(start.state.remainder == -1)
            }
            try #require(start.state.quotient == lhs / rhs)
            try #require(start.state.remainder == lhs % rhs)
        }
        print("Semantic probe · signed-arithmetic · six signed starts agree with plain Swift and the generated graph exhausts twelve states")
    }

    @Test("Pinned TLC accepts the independently specified quotient and remainder for every signed input",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredSignedMatrix() throws {
        typealias Machine = SwiftSignedMatrixModel.Machine
        let scenario = CheckRequest<Machine>("SignedMatrix", checking: Set(Machine.Property.allCases), deadlock: nil)
        let rendered = try checkedScenario(scenario, in: "SwiftIntegerArithmeticFixtures.swift")
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "signed-swift-integers")
        try #require(distinct == 12, "\(stdout)")
        print("Semantic probe · signed-arithmetic-tlc · pinned TLC exhausts twelve states with the independent signed result invariant")
    }

    @Test("The export guards an integer operation in a called helper")
    func helperFailure() throws {
        let turn = try CheckedTurn(machine: SwiftHelperDivisionFailureModel.Machine.self, in: "SwiftIntegerArithmeticFixtures.swift")
        #expect(turn.bundle.cfg.contains("INVARIANT compute_defined\n"))
        #expect(try turn.definition(turn.safety("compute")) == "quotient_defined(dividend, divisor)")
        #expect(try turn.definition("quotient_defined") == "denominator /= 0")
        #expect(try turn.definition(turn.failure("compute")) == "quotient_failure(dividend, divisor)")
        #expect(try turn.definition("quotient_failure") == #"<<"divisionByZero", <<denominator>>>>"#)
    }

    #if os(macOS) || os(Linux)
    @Test("A division by zero in the author's action stops the process")
    func divisionByZeroStops() async {
        expectTrap(.division, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let machine = try SwiftHelperDivisionFailureModel.Machine.makeMachine()
            try atTrap { try machine.successors(for: .compute) }
        })
    }
    #endif

    @Test("Pinned TLC observes the evaluation guard when a called helper divides by zero",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredHelperFailure() throws {
        let bundle = try CheckedTurn(machine: SwiftHelperDivisionFailureModel.Machine.self,
            in: "SwiftIntegerArithmeticFixtures.swift").bundle
        let (outcome, output) = try pinnedTLCRun(bundle: bundle, id: "swift-helper-division-by-zero")
        #expect(outcome == .safetyViolation, "\(output)")
        #expect(output.contains("Invariant compute_defined is violated"), "\(output)")
    }

}
