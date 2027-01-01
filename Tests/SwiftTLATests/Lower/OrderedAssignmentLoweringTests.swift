import Foundation
import UpstreamParity
import SwiftTLAExport
import Testing
import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport
import SwiftTLADeclarationExpansion
import SwiftTLAMacros
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

@Suite("Ordered assignment lowering")
struct OrderedAssignmentLoweringTests {
    @Test("A dependent initializer preserves the scheduled write in a separate action")
    func otherIntInitializerRetainsActionCheck() throws {
        let source = """
            @TLAModel
            struct OtherIntInitializer {
                private(set) var first: Int
                private(set) var second: Int

                init() {
                    first = 1
                    second = first * 2
                }

                @TLAName("algorithm") @Process private static func run() async throws {
                    try await step()
                }

                @Step private mutating func step() { first = second }
            }
            """
        let checked = try checkedModel(source: source, declaration: "OtherIntInitializer")
        let first = try #require(checked.fields.firstIndex { $0.name.swift == "first" })
        let second = try #require(checked.fields.firstIndex { $0.name.swift == "second" })
        guard case .value(let firstStart) = checked.fields[first].start,
              case .value(let secondStart) = checked.fields[second].start,
              case .apply(.intMultiply, let operands) = secondStart.kind else {
            Issue.record("Expected the two dependent initializers")
            return
        }
        #expect(firstStart.kind == .int(1))
        #expect(operands.map(\.kind) == [.field(.init(first)), .int(2)])

        try #require(checked.processes.count == 1)
        let process = try #require(checked.processes.first)
        #expect(process.positions.cases.map(\.text) == ["step", "Done"])
        guard case .value(let initialPosition) = checked.fields[process.position.index].start else {
            Issue.record("Expected an initial process position")
            return
        }
        #expect(initialPosition.kind == .enumCase(0, []))
        try #require(process.steps.count == 1)
        let actionIndex = try #require(process.steps.first)
        try #require(checked.actions.indices.contains(actionIndex))
        let action = checked.actions[actionIndex]
        #expect(action.name.swift == "step")
        try #require(action.body.count == 3)
        guard case .when(let condition, _) = action.body[0],
              case .apply(.equal, let entry) = condition.kind,
              case .assign(let target, let value, _) = action.body[1],
              case .assign(let position, let next, _) = action.body[2] else {
            Issue.record("Expected the process guard, scheduled write, and terminal position update in order")
            return
        }
        #expect(entry.map(\.kind) == [.field(process.position), .enumCase(0, [])])
        #expect(target.index == first && value.kind == .field(.init(second)))
        #expect(position == process.position && next.kind == .enumCase(1, []))
        let rendered = try checked.exported()
        #expect(rendered.configuration.contains("CHECK_DEADLOCK TRUE"))
        #expect(rendered.tla.contains("first' = second"))
    }

    private enum Symbol: Equatable {
        case initial(String)
        case literal(TLAValue)
    }

    private enum InvalidShape: Error {
        case rendered
    }

    private func initial(_ roots: [String]) -> [String: Symbol] {
        Dictionary(uniqueKeysWithValues: roots.map { ($0, .initial($0)) })
    }

    private func definition(_ name: String, in module: String) throws -> String {
        let header = name + " =="
        let definitions = module.components(separatedBy: "\n\n").filter { $0.hasPrefix(header) }
        try #require(definitions.count == 1)
        return String(definitions[0].dropFirst(header.count))
    }

    /// Interpret the checked writer's closed fragment for these tests. Every character
    /// must belong to a binding, a guard, a write or an explicit unchanged field.
    private func renderedResult(_ declaration: String, roots: [String], from position: String? = nil) throws -> [String: Symbol] {
        let pattern = try NSRegularExpression(pattern: #"\s+|==|/\\|<<|>>|,|=|[A-Za-z_][A-Za-z0-9_]*'?|-?[0-9]+|"[A-Za-z]+""#)
        let text = declaration as NSString
        var tokens: [String] = []
        var offset = 0
        while offset < text.length {
            guard let match = pattern.firstMatch(in: declaration, range: NSRange(location: offset, length: text.length - offset)),
                  match.range.location == offset else { throw InvalidShape.rendered }
            let token = text.substring(with: match.range)
            if !token.first!.isWhitespace { tokens.append(token) }
            offset = match.range.upperBound
        }
        let original = initial(roots)
        var bindings: [String: Symbol] = [:]
        var writes: [String: Symbol] = [:]
        var remaining = tokens[...]
        func next() throws -> String {
            guard let token = remaining.popFirst() else { throw InvalidShape.rendered }
            return token
        }
        func take(_ expected: String) throws {
            guard try next() == expected else { throw InvalidShape.rendered }
        }
        func atom() throws -> Symbol {
            let token = try next()
            if let number = Int(token) { return .literal(.int(number)) }
            if token == "TRUE" { return .literal(.bool(true)) }
            if token == "FALSE" { return .literal(.bool(false)) }
            if token.first == "\"" { return .literal(.string(String(token.dropFirst().dropLast()))) }
            guard let value = bindings[token] ?? original[token] else { throw InvalidShape.rendered }
            return value
        }
        func write(_ name: String, _ symbol: Symbol) throws {
            guard original[name] != nil, writes.updateValue(symbol, forKey: name) == nil else { throw InvalidShape.rendered }
        }
        if remaining.first == "/\\" { try take("/\\") }
        if let position {
            try take("position")
            try take("=")
            try take("\"\(position)\"")
            try take("/\\")
        }
        while remaining.first == "LET" {
            try take("LET")
            let name = try next()
            guard name.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil,
                  original[name] == nil, bindings[name] == nil else { throw InvalidShape.rendered }
            try take("==")
            let value = try atom()
            bindings[name] = value
            try take("IN")
        }
        repeat {
            let target = try next()
            if target == "UNCHANGED" {
                let tuple = remaining.first == "<<"
                if tuple { try take("<<") }
                while true {
                    let name = try next()
                    try write(name, .initial(name))
                    guard tuple, remaining.first == "," else { break }
                    try take(",")
                }
                if tuple { try take(">>") }
            } else {
                guard target.hasSuffix("'") else { throw InvalidShape.rendered }
                try take("=")
                try write(String(target.dropLast()), atom())
            }
            if remaining.isEmpty { break }
            try take("/\\")
        } while true
        guard writes.count == original.count else { throw InvalidShape.rendered }
        return writes
    }

    @Test("A control-free process loop preserves ordered source writes through both emitters")
    func authoredLoopPreservesOrderedWrites() throws {
        let compiled = try compiledFixture(OrderedAlgorithmCopyProofModel.self, in: "OrderedStepFixtures.swift")
        let roots = ["first", "second"]
        // Both writes in the authored copy turn read the entry value of second.
        let expected: [String: Symbol] = ["first": .initial("second"), "second": .initial("second")]
        let file = testSourceFile("OrderedStepFixtures.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let checked = try checkedModel(source: source, declaration: "OrderedAlgorithmCopyProofModel", file: file.path)
        let first = try #require(checked.fields.firstIndex { $0.name.swift == "first" })
        let second = try #require(checked.fields.firstIndex { $0.name.swift == "second" })
        let process = try #require(checked.processes.first)
        let step = try #require(process.steps.first)
        let action = checked.actions[step]
        #expect(action.name.swift == "copy")
        try #require(action.body.count == 4)
        guard case .when(let condition, _) = action.body[0],
              case .apply(.equal, let positionCheck) = condition.kind,
              case .assign(let firstWrite, let firstValue, _) = action.body[1],
              case .assign(let secondWrite, let secondValue, _) = action.body[2],
              case .assign(let position, let repeatPosition, _) = action.body[3] else {
            Issue.record("Expected the two ordered writes between process position checks")
            return
        }
        #expect(positionCheck.map(\.kind) == [.field(process.position), .enumCase(0, [])])
        #expect(firstWrite.index == first && firstValue.kind == .field(.init(second)))
        #expect(secondWrite.index == second && secondValue.kind == .field(.init(first)))
        #expect(position == process.position && repeatPosition.kind == .enumCase(0, []))

        let turn = try CheckedTurn(machine: OrderedAlgorithmCopyProofModel.self, in: "OrderedStepFixtures.swift")
        let declaration = try definition(turn.action("copy"), in: turn.bundle.tla)
        let written = try renderedResult(declaration, roots: roots + ["position"], from: "copy")
        #expect(written == expected.merging(["position": .literal(.string("copy"))]) { _, new in new })
        // The machine the macro generates from the authored struct calls its `copy` step.
        _ = try compiled.nativeMembers()

        let machine = try OrderedAlgorithmCopyProofModel(configuredWith: .init())
        #expect(machine.first == 1 && machine.second == 2)
        let successors = try machine.successors(for: .copy)
        #expect(successors.count == 1)
        #expect(successors.first?.first == 2)
        #expect(successors.first?.second == 2)
    }

    @Test("A sequential process step preserves its complete control location in both outputs")
    func sequentialStepPreservesControlLocation() throws {
        let turn = try CheckedTurn(machine: SequentialCopyProofModel.self, in: "OrderedStepFixtures.swift")
        let copy = try definition(turn.action("copy"), in: turn.bundle.tla)
        let written = try renderedResult(copy, roots: ["first", "second", "position"], from: "copy")
        #expect(written == ["first": .initial("second"), "second": .initial("second"), "position": .literal(.string("finish"))])

        let machine = try SequentialCopyProofModel(configuredWith: .init())
        let pc = try #require(TLAStateProjection.Token(validating: "position"))
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: pc) == .string("copy"))
        let successors = try machine.successors(for: .copy)
        let successor = try #require(successors.count == 1 ? successors.first : nil)
        #expect(successor.first == 2 && successor.second == 2)
        #expect(try successor.formalProjection(of: successor.snapshot).value(for: pc)
            == .string("finish"))
    }

    @Test("Successful ordered Int action supplies authored and physical assignment proof")
    func successfulIntActionSuppliesAssignmentProof() throws {
        let initial = try SequentialDependentIntInitialProofModel(configuredWith: .init())
        let successors = try initial.successors()
        try #require(successors.count == 1)
        let successor = try #require(successors.first)
        #expect(successor.machine.first == 5)
        #expect(successor.machine.second == 4)
    }

    @Test("Generated ordered Int validation retains initial failures and selected checks")
    func orderedIntValidationKeepsInitialOutcomes() throws {
        // The checks are selected on the rendered output, so the model needs no in-model validation.
        // A wide zero preserves the start and makes the action's overflow check observable.
        let model = try checkedModel(source: """
            @TLAModel
            struct OrderedIntValidationOutput {
                private(set) var value = 9_223_372_036_854_775_807 - 9_223_372_036_854_775_807

                @TLAName("algorithm") @Process private static func run() async throws {
                    try await step()
                }

                @Step private mutating func step() { value += 1 }

                @Invariant var selected: Bool { true }
                @Invariant var omitted: Bool { false }
            }
            """, declaration: "OrderedIntValidationOutput")
        let rendered = try model.exportedForComparison()
        #expect(rendered.configuration.contains("INVARIANT selected\n"))
        #expect(rendered.configuration.contains("INVARIANT omitted\n"))
        #expect(rendered.tla.contains("__SwiftIntCanAdd(value,"))
        let selected = try #require(TLAName("selected"))
        for selection: Set<TLAName> in [[selected], []] {
            let config = try rendered.checks.selecting(selection, checkDeadlock: false)
            #expect(config.contains("INVARIANT selected\n") == !selection.isEmpty)
            #expect(!config.contains("INVARIANT omitted\n"))
            #expect(config.contains("INVARIANT step_defined\n"))
            #expect(config.contains("INVARIANT TypeOK\n"))
            #expect(config.contains("CHECK_DEADLOCK FALSE\n"))
        }
    }

    @Test("The emitted TLA assignment action has the source's complete symbolic result")
    func renderedCopyKeepsOrderedReadsAndTargets() throws {
        let roots = ["first", "second"]
        let expected: [String: Symbol] = ["first": .initial("second"), "second": .initial("second")]
        let turn = try CheckedTurn(machine: GeneratedAtomicCopyProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift")
        let name = try turn.action("copy")
        let declaration = try definition(name, in: turn.bundle.tla)
        #expect(turn.bundle.tla.contains("\nNext == \(name)\n"))
        #expect(try renderedResult(declaration, roots: roots) == expected)
        let wrong = declaration.replacingOccurrences(of: "second' =", with: "first' =")
        try #require(wrong != declaration)
        #expect(throws: InvalidShape.self) { try renderedResult(wrong, roots: roots) }
        #expect(throws: InvalidShape.self) { try renderedResult("TRUE", roots: roots) }
    }
}
