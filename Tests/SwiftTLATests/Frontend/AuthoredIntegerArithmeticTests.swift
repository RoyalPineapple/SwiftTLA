@testable import SwiftTLA
@testable import SwiftTLACompiler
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

    @Test("The Swift remainder operator rejects a formal Boolean operand")
    func rejectsNonIntegerRemainderOperand() throws {
        let client = try runExternalGeneratedConsumer("""
        import SwiftTLA
        @main struct Client {
            static func main() {
                _ = Expr<Int>(7) % Expr<Bool>(true)
            }
        }
        """)
        try #require(client.status != 0)
        #expect(client.output.split(separator: "\n").contains {
            $0.contains("GeneratedConsumer.swift:4:") && $0.contains(": error:")
        }, "\(client.output)")
    }

    @Test("Swift division has the same result in raw, typed, state-dependent, and helper expressions")
    func divisionAcrossPlacements() throws {
        let dividend = 5
        let divisor = -2
        let expected = dividend / divisor
        for action: SignedDivisionOutputModel.Action in [.divide, .formalDivide, .formalLocal, .rawLocal, .stateDivide, .helperDivide] {
            var machine = try SignedDivisionOutputModel.Machine.makeMachine()
            try machine.send(action)
            #expect(machine.state.quotient == expected, "\(action)")
        }

        var formal = try SignedDivisionOutputModel.Machine.makeMachine()
        try formal.send(.integerDivide)
        #expect(formal.state.quotient == -3)
    }

    @Test("Swift remainder has the dividend's sign and accepts either divisor sign")
    func remainderAcrossPlacements() throws {
        let dividend = -5
        let divisor = 2
        let cases: [(SignedModuloOutputModel.Action, Int)] = [
            (.modulo, dividend % divisor),
            (.literalModulo, dividend % divisor),
            (.negativeModulo, 3 % -divisor),
        ]
        for (action, expected) in cases {
            var machine = try SignedModuloOutputModel.Machine.makeMachine()
            try machine.send(action)
            #expect(machine.state.remainder == expected, "\(action)")
        }
    }

    @Test("Swift division reports a reached left operand failure first")
    func firstOperandFailure() throws {
        var machine = try SwiftOperandFailureOrderModel.Machine.makeMachine()
        let before = machine.snapshot
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])) {
            try machine.send(.compute)
        }
        #expect(machine.snapshot == before)
    }

    @Test("Int.min remainder by minus one fails before committing an update")
    func remainderOverflow() throws {
        var machine = try SignedModuloOutputModel.Machine.makeMachine()
        let before = machine.snapshot
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.remainder, operands: [Int.min, -1])) {
            try machine.send(.overflowRemainder)
        }
        #expect(machine.snapshot == before)
    }

    @Test("Checked Swift quotient and remainder agree with plain Swift across signs and integer limits")
    func signedMachineIntegers() throws {
        let inputs = [Int.min, -7, -1, 0, 1, 7, Int.max]
        for dividend in inputs {
            for divisor in inputs where divisor != 0 && (dividend != .min || divisor != -1) {
                let lhs = Expr<Int>(dividend)
                #expect(try compiledValue((lhs / divisor).raw) == .int(dividend / divisor))
                #expect(try compiledValue((lhs % divisor).raw) == .int(dividend % divisor))
            }
        }
        let lhs = Expr<Int>(5)
        #expect(try compiledValue(lhs.integerDivided(by: -2).raw) == .int(-3))
        #expect(try compiledValue((-lhs).modulo(3).raw) == .int(1))
    }

    @Test("Swift division failure in the emitted action follows the left-to-right check")
    func formalFirstOperandFailure() throws {
        let program = try compiledFixture(SwiftOperandFailureOrderModel.self, in: "SwiftIntegerArithmeticFixtures.swift").program
        let action = try #require(program.behavior.actions.first)
        let renderer = TLAEmitter(moduleName: "SwiftOperandFailureOrderModel", reservedNames: [],
            layout: program.layout, bindings: .init(binders: program.binderNames), operators: .init(),
            actions: program.behavior.actions, functions: program.functions)
        let failures = try renderer.evaluationFailures(action.body, ordinal: 0).sites
        try #require(failures.count >= 2)
        guard case .overflow(.addition, _, _) = failures[0].payload, case .divisionByZero = failures[1].payload else {
            Issue.record("The emitted action must report overflow before the right operand is reached")
            return
        }
        #expect(failures[1].predicate.text.contains("ELSE FALSE"))
    }

    @Test("Generated checking exhausts the signed inputs and reaches independently expected outcomes")
    func nativeSignedMatrix() throws {
        typealias Machine = SwiftSignedMatrixModel.Machine
        let scenario = Machine.ValidationScenario.run("SignedMatrix", checking: Set(Machine.Property.allCases), deadlock: nil)
        let graph = try scenario.explore(maximumStates: 24)
        try #require(graph.safetyViolations.isEmpty)
        try #require(graph.transitions.count == 12)

        let starts = try scenario.initialMachines()
        try #require(starts.count == 6)
        for var start in starts {
            let lhs = start.state.dividend
            let rhs = start.state.divisor
            try start.send(.compute)
            try #require(start.state.quotient == lhs / rhs)
            try #require(start.state.remainder == lhs % rhs)
        }
        print("Semantic probe · signed-arithmetic · six signed starts agree with plain Swift and the generated graph exhausts twelve states")
    }

    @Test("Pinned TLC accepts the independently specified quotient and remainder for every signed input",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredSignedMatrix() throws {
        typealias Machine = SwiftSignedMatrixModel.Machine
        let scenario = Machine.ValidationScenario.run("SignedMatrix", checking: Set(Machine.Property.allCases), deadlock: nil)
        let rendered = try compiledFixture(SwiftSignedMatrixModel.self, in: "SwiftIntegerArithmeticFixtures.swift")
            .render(validation: scenario)
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "signed-swift-integers")
        try #require(distinct == 12, "\(stdout)")
        print("Semantic probe · signed-arithmetic-tlc · pinned TLC exhausts twelve states with the independent signed result invariant")
    }

    @Test("An integer operation in a helper preserves the reached failure and rollback")
    func helperFailure() throws {
        var machine = try SwiftHelperDivisionFailureModel.Machine.makeMachine()
        let before = machine.snapshot
        #expect(throws: NativeMachineEvaluationError.divisionByZero) { try machine.send(.compute) }
        #expect(machine.snapshot == before)

        let rendered = try compiledFixture(SwiftHelperDivisionFailureModel.self, in: "SwiftIntegerArithmeticFixtures.swift").render()
        #expect(rendered.intrinsicInvariantNames.contains("__SwiftTLAEvaluationOK"))
        let source = rendered.tlaBundle.root.tla
        #expect(source.contains("LOCAL __SwiftTLACheckedCall"))
        #expect(source.split(separator: "\n").contains {
            $0.hasPrefix("__SwiftTLADivisionByZeroFailure") && $0.contains("__SwiftTLACheckedCall")
        })
    }

    @Test("Pinned TLC observes the evaluation guard when a called helper divides by zero",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredHelperFailure() throws {
        let rendered = try compiledFixture(SwiftHelperDivisionFailureModel.self, in: "SwiftIntegerArithmeticFixtures.swift").render()
        let bundle = try rendered.tlaBundle(checking: [], checkDeadlock: false)
        let (outcome, output) = try pinnedTLCRun(bundle: bundle, id: "swift-helper-division-by-zero")
        #expect(outcome == .safetyViolation, "\(output)")
        #expect(output.contains("Invariant __SwiftTLAEvaluationOK is violated"), "\(output)")
    }

    @Test("Mixed quotient and remainder placements retain their values inside a typed action domain")
    func mixedArithmeticDomain() throws {
        let start = try SwiftArithmeticPlacementModel.Machine.makeMachine()
        let outcomes = try start.successors(for: .choose)
        let allComputed = outcomes.allSatisfy(\.state.computed)
        #expect(allComputed)
        #expect(outcomes.count == 9)
        let input = start.state.dividend
        let divisor = start.state.divisor
        let values = [input % divisor, input % divisor, input / divisor, input / divisor,
                      input / divisor, input % divisor, -3, 2, (input + 2) / -1]
        let expected = Set(values.enumerated().map { 10 * $0.element + $0.offset + 1 })
        #expect(Set(outcomes.map(\.state.result)) == expected)
    }

    @Test("Pinned TLC exhausts the mixed Swift and formal arithmetic action domain",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredMixedArithmeticDomain() throws {
        typealias Machine = SwiftArithmeticPlacementModel.Machine
        let scenario = Machine.ValidationScenario.run("ArithmeticPlacement", checking: Set(Machine.Property.allCases), deadlock: nil)
        let rendered = try compiledFixture(SwiftArithmeticPlacementModel.self, in: "SwiftIntegerArithmeticFixtures.swift")
            .render(validation: scenario)
        let (distinct, output) = try pinnedTLCDistinctStates(rendered, id: "arithmetic-placement-domain")
        #expect(distinct == 10, "\(output)")
    }

}
