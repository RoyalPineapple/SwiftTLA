import Foundation
import Testing
import UpstreamParity
@testable import SwiftTLA

struct ImportedModuleByNameExportTests {
    private static let arithmetic = """
        @TLAModel struct ParameterizedArithmetic {
            let Base: Int
            private(set) var operand = 3
            private func AddBase(_ number: Int) -> Int { number + Base }
            @Action mutating func stay() throws { try #when(operand == 3) }
        }
        """

    private func twoInstances() throws -> TLAModuleBundle {
        try CheckedTurn(source: """
            \(Self.arithmetic)
            @TLAModel struct TwoInstances {
                private(set) var value = 3
                @Action mutating func Stay() throws { try #when(value == 3) }
                @Refinement var Math: ParameterizedArithmetic {
                    ParameterizedArithmetic(Base: 2, operand: value)
                }
                @Refinement var Other: ParameterizedArithmetic {
                    ParameterizedArithmetic(Base: 5, operand: value)
                }
            }
            """, declaration: "TwoInstances").bundle
    }

    @Test("two instances of one module with different substitutions use one imported file")
    func writesInstancesWithSubstitutions() throws {
        let bundle = try twoInstances()
        let source = bundle.tla
        #expect(source.contains("\nMath_target == INSTANCE ParameterizedArithmetic WITH Base <- 2, operand <- value\n"))
        #expect(source.contains("\nOther_target == INSTANCE ParameterizedArithmetic WITH Base <- 5, operand <- value\n"))
        #expect(source.contains("\nMath == Math_target!Spec\n"))
        #expect(source.contains("\nOther == Other_target!Spec\n"))
        #expect(!source.contains("resolvedFunction"))
        #expect(!source.contains("RECURSIVE"))
        #expect(bundle.imports.map(\.name) == ["ParameterizedArithmetic"])
        let target = try #require(bundle.imports.first)
        #expect(target.tla.contains("\nCONSTANT Base\n"))
        #expect(target.tla.contains("\nAddBase(number) == number + Base\n"))
        guard case .compiled(_, _, let dependencies) = bundle.provenance else {
            Issue.record("Expected checked import dependencies")
            return
        }
        #expect(dependencies.map(\.structuralPath) == [["Math_target"], ["Other_target"]])
    }

    @Test("TLC rejects swapped instance arguments at AddsBase", .enabled(if: pinnedTLCIsInstalled))
    func swappedInstanceArgumentsViolateInvariant() throws {
        let bundle = try twoInstances()
        // The probe states the two arithmetic expectations independently of the mapping.
        // A wrapper leaves both the target and the checked root untouched in the control run.
        let name = "InstanceArgumentsProbe"
        let probe = """
            ---- MODULE \(name) ----
            EXTENDS TwoInstances
            AddsBase == Math_target!AddBase(value) = 5
            AddsOther == Other_target!AddBase(value) = 8
            ====
            """
        let cfg = """
            SPECIFICATION Spec
            INVARIANT AddsBase
            INVARIANT AddsOther
            CHECK_DEADLOCK FALSE
            """
        let runner = ExecutableFieldIdentityTests()
        let original = try runner.runProbe(bundle: bundle, root: bundle.tla, name: name,
            probe: probe, cfg: cfg, id: "instance-arguments-original")
        try #require(original.outcome == .completed, "\(original.output)")

        var lines = bundle.tla.components(separatedBy: "\n")
        let mathPrefix = "Math_target == INSTANCE ParameterizedArithmetic WITH Base <- "
        let otherPrefix = "Other_target == INSTANCE ParameterizedArithmetic WITH Base <- "
        let math = try #require(lines.firstIndex(of: mathPrefix + "2, operand <- value"), "\(bundle.tla)")
        let other = try #require(lines.firstIndex(of: otherPrefix + "5, operand <- value"), "\(bundle.tla)")
        let mathOperand = String(lines[math].dropFirst(mathPrefix.count))
        let otherOperand = String(lines[other].dropFirst(otherPrefix.count))
        lines[math] = mathPrefix + otherOperand
        lines[other] = otherPrefix + mathOperand

        let mutated = try runner.runProbe(bundle: bundle, root: lines.joined(separator: "\n"), name: name,
            probe: probe, cfg: cfg, id: "instance-arguments-swapped")
        #expect(mutated.outcome == .safetyViolation, "\(mutated.output)")
        let violations = mutated.output.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("Error: Invariant ") }
        #expect(violations == ["Error: Invariant AddsBase is violated by the initial state:"], "\(mutated.output)")
    }

    @Test("an instance can substitute a state variable")
    func writesInstanceWithStateSubstitution() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct VariableArithmetic {
                private(set) var Base = 3
                private func AddBase(_ number: Int) -> Int { number + Base }
                @Action mutating func stay() throws { try #when(Base == 3) }
                @Invariant var AddsItsState: Bool { AddBase(Base) == 6 }
            }
            @TLAModel struct StateInstance {
                private(set) var value = 3
                @Action mutating func Stay() throws { try #when(value == 3) }
                @Refinement var Math: VariableArithmetic { VariableArithmetic(Base: value) }
            }
            """, declaration: "StateInstance")
        #expect(turn.bundle.tla.contains("\nMath_target == INSTANCE VariableArithmetic WITH Base <- value\n"))
        #expect(try turn.definition("Math") == "Math_target!Spec")
        #expect(!turn.bundle.tla.contains("resolvedFunction"))
        let target = try #require(turn.bundle.imports.first)
        #expect(target.tla.contains("\nVARIABLE Base\n"))
        #expect(target.tla.contains("\nAddsItsState == AddBase(Base) = 6\n"))
    }

    @Test("a Swift library operator is linked under its qualified name", arguments: ["PlainArithmetic", "Functions"])
    func callsLibraryOperatorByName(_ library: String) throws {
        let turn = try CheckedTurn(source: """
            @TLALibrary enum \(library) {
                static func Twice(_ number: Int) -> Int { number * 2 }
            }
            @TLAModel struct Extended {
                private(set) var value = 3
                @Action mutating func Stay() throws { try #when(value == 3) }
                @Invariant var Doubles: Bool { \(library).Twice(value) == 6 }
            }
            """, declaration: "Extended")
        // A coincident CommunityModules name must never introduce an external dependency.
        #expect(turn.bundle.imports.isEmpty)
        #expect(turn.bundle.tla.contains("\nEXTENDS Integers\n"))
        #expect(turn.bundle.tla.contains("\n\(library)_Twice(number) == number * 2\n"))
        #expect(try turn.definition("Doubles") == "\(library)_Twice(value) = 6")
        #expect(!turn.bundle.tla.contains("resolvedFunction"))
    }

    @Test("an instance whose substitution calls a definition keeps the root's own definition")
    func substitutionWithCall() throws {
        let turn = try CheckedTurn(source: """
            \(Self.arithmetic)
            @TLAModel struct CalledBase {
                private(set) var value = 3
                private func Two() -> Int { 2 }
                @Action mutating func Stay() throws { try #when(value == 3) }
                @Refinement var Math: ParameterizedArithmetic {
                    ParameterizedArithmetic(Base: Two(), operand: value)
                }
            }
            """, declaration: "CalledBase")
        #expect(try turn.definition("Two") == "2")
        #expect(turn.bundle.tla.contains("\nMath_target == INSTANCE ParameterizedArithmetic WITH Base <- Two, operand <- value\n"))
        #expect(try turn.definition("Math") == "Math_target!Spec")
        #expect(!turn.bundle.tla.contains("AddBase("))
    }

    @Test("a model with an algorithm writes the INSTANCE line and calls its specification by name")
    func writesInstanceBesideAnAlgorithm() throws {
        let turn = try CheckedTurn(source: """
            \(Self.arithmetic)
            @TLAModel struct AlgorithmInstance {
                private(set) var value = 3
                @TLAName("AlgorithmInstance") @Process private static func run() async throws { try await done() }
                @Step private mutating func done() { value = 3 }
                @Refinement var Math: ParameterizedArithmetic {
                    ParameterizedArithmetic(Base: 2, operand: value)
                }
            }
            """, declaration: "AlgorithmInstance")
        let source = turn.bundle.tla
        #expect(source.contains("\nMath_target == INSTANCE ParameterizedArithmetic WITH Base <- 2, operand <- value\n"))
        #expect(try turn.definition("Math") == "Math_target!Spec")
        #expect(!source.contains("AddBase(") && !source.contains("resolvedFunction"))
        #expect(turn.bundle.imports.map(\.name) == ["ParameterizedArithmetic"])
    }
}
