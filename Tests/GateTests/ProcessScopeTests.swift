import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct ProcessScopeTests {
    private func checked(_ source: String) throws -> Model {
        let result = Gate.check(source: source, file: "Scoped.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first)
    }

    @Test func aReturnAfterAnIfReadsTheOuterValue() throws {
        let model = try checked("""
            @TLAModel struct Scoped {
                private(set) var result = false
                private(set) var seen = false
                @Process private static func run() async throws {
                    if try await check() { try await finish() }
                }
                @Step private mutating func check() -> Bool {
                    if !seen {
                        let result = true
                        seen = result
                    } else { return false }
                    return result
                }
                @Step private mutating func finish() { result = true }
            }
            """)
        let check = try #require(model.actions.first)
        guard case .branch(_, let yes, _, _) = check.body.last,
              case .branch(let test, _, _, _) = yes.last, case .field(let field) = test.kind else {
            Issue.record("Expected a second branch testing the outer result field")
            return
        }
        #expect(model.fields[field.index].name.swift == "result")
        #expect(try model.exported().tla.contains("IF result THEN"))
    }

    @Test(arguments: ["", "if done { break }"])
    func aKeptBoolCannotMakeTheProcessSpin(body: String) throws {
        let source = """
            @TLAModel struct Spin {
                private(set) var ready = true
                @Process private static func run() async throws {
                    let done = try await stop()
                    let flag = try await sample()
                    while flag { \(body) }
                }
                @Step private func stop() -> Bool { !ready }
                @Step private func sample() -> Bool { ready }
            }
            """
        let result = Gate.check(source: source, file: "Spin.swift")
        let error = try #require(result.diagnostics.first)
        #expect(error.message.contains("Each path back to a process loop must await a step."))
        #expect(String(decoding: Array(source.utf8)[error.span.utf8], as: UTF8.self) == "while")
    }

    @Test func aStepParameterCannotChangeAnotherArgument() throws {
        let model = try checked("""
            @TLAModel struct Family {
                private(set) var total = 0
                @Process private static func run(@In(1...2) id: Int) async throws {
                    try await put(7, id)
                }
                @Step private mutating func put(_ id: Int, _ other: Int) {
                    total = id + other
                }
            }
            """)
        let put = try #require(model.actions.first)
        try #require(put.body.count >= 3)
        guard case .local(_, let first, _) = put.body[1], case .int(7) = first.kind,
              case .local(_, let second, _) = put.body[2], case .parameter(let family) = second.kind else {
            Issue.record("Expected arguments 7 and the family ID")
            return
        }
        #expect(family.index == 0)
    }

    @Test func aStepInputUsesItsOwnBindingWhenItShadowsASavedResult() throws {
        let model = try checked("""
            @TLAModel struct Handoff {
                private(set) var total = 0
                @Process private static func run() async throws {
                    let amount = try await sample()
                    try await put(7, plus: amount)
                }
                @Step private func sample() -> Int { 4 }
                @Step private mutating func put(_ amount: Int, plus other: Int) { total = amount + other }
            }
            """)
        let put = try #require(model.processes.first?.plan?.turns.last)
        #expect(put.inputs.map(\.name) == ["amount", "other"])
        #expect(put.inputs.map(\.label) == [nil, "plus"])
        guard case .local(let saved, _, _) = put.bindings.first,
              case .local(let literal, let seven, _) = put.bindings.dropFirst().first, case .int(7) = seven.kind,
              case .local(let second, let reference, _) = put.bindings.last, case .local(let caller) = reference.kind else {
            Issue.record("Expected a saved value and two step inputs")
            return
        }
        #expect(put.inputs.map(\.binding) == [literal, second])
        #expect(caller == saved)
        #expect(caller != literal)
    }

    @Test func aStepCannotSeeTheFamilyParameterOrAValueKeptByTheCaller() throws {
        let model = try checked("""
            @TLAModel struct Family {
                private(set) var id = 4
                let count: Int
                private(set) var total = 0
                @Process private static func run(@In(1...2) id: Int) async throws {
                    let count = try await sample()
                    try await put(count)
                }
                @Step private func sample() -> Int { 7 }
                @Step private mutating func put(_ input: Int) {
                    total = id + count
                }
            }
            """)
        let put = try #require(model.actions.last)
        let values = put.body.compactMap { statement -> Expr? in
            guard case .assign(let id, let value, _) = statement, model.fields[id.index].name.swift == "total" else { return nil }
            return value
        }
        let sum = try #require(values.first)
        guard case .apply(.intAdd, let operands) = sum.kind, case .field(let left) = operands[0].kind,
              case .setting(let right) = operands[1].kind else {
            Issue.record("Expected the step to read its own fields")
            return
        }
        #expect(model.fields[left.index].name.swift == "id")
        #expect(model.settings[right.index].name.swift == "count")
    }

    @Test func aNestedProcedureReadsItsParametersInsideExpressions() throws {
        let model = try checked("""
            @TLAModel struct Nested {
                private(set) var number = 0
                @Process private static func run() async throws {
                    try await outer(7)
                }
                private func outer(_ number: Int) async throws { try await inner(number + 1) }
                private func inner(_ number: Int) async throws { try await put(number * 2) }
                @Step private mutating func put(_ input: Int) { number = input }
            }
            """)
        #expect(model.dump.contains("let input = intMultiply(intAdd(7, 1), 2)"), "\(model.dump)")
    }

    @Test func aProcedureCannotRereadChangingStateInsteadOfKeepingItsArgument() throws {
        let source = """
            @TLAModel struct Changing {
                private(set) var value = 0
                @Process private static func run() async throws { try await outer() }
                private func outer() async throws { try await inner(value) }
                private func inner(_ old: Int) async throws {
                    try await change()
                    try await restore(old)
                }
                @Step private mutating func change() { value = 1 }
                @Step private mutating func restore(_ old: Int) { value = old }
            }
            """
        let error = try #require(Gate.check(source: source, file: "Changing.swift").diagnostics.first)
        #expect(error.message.contains("Pass a value kept by the process"))
        #expect(String(decoding: Array(source.utf8)[error.span.utf8], as: UTF8.self) == "value")
    }
}
