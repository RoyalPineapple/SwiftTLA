import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct MutatingHelperTests {
    @Test func aCallCapturesArgumentsBeforeWritesAndCannotSeeCallerLocals() throws {
        let result = Gate.check(source: """
            @TLAModel struct Transfer {
                private(set) var value = 1
                private(set) var copied = 0

                @Action mutating func move() {
                    let value = 3
                    self.replace(value, previous: self.value)
                    copied += value
                }

                private mutating func replace(_ replacement: Int, previous original: Int) {
                    let before = value
                    value = replacement
                    copy(original, plus: before)
                }

                private mutating func copy(_ old: Int, plus amount: Int) { copied = old + amount }
            }
            """, file: "Transfer.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        #expect(model.actions.map(\.name.swift) == ["move"])
        let body = try #require(model.actions.first?.body)
        try #require(body.count == 9)
        guard case .local(let local, _, _) = body[0],
              case .local(let replacement, let input, _) = body[1],
              case .local(let original, let argument, _) = body[2],
              case .local(let before, let read, _) = body[3],
              case .assign(let field, let update, _) = body[4],
              case .local(_, let first, _) = body[5],
              case .local(_, let second, _) = body[6],
              case .assign(_, let last, _) = body[8],
              case .apply(_, let operands) = last.kind else {
            Issue.record("The two calls must bind their values before each write.")
            return
        }
        #expect(input.kind == .local(local))
        #expect(argument.kind == .field(field))
        #expect(read.kind == .field(field))
        #expect(update.kind == .local(replacement))
        #expect(first.kind == .local(original))
        #expect(second.kind == .local(before))
        #expect(operands.last?.kind == .local(local))
        _ = try model.exported()
    }

    @Test func repeatedCallsMakeIndependentChoicesInsideOneAction() throws {
        let result = Gate.check(source: """
            @TLAModel struct Counter {
                private(set) var value = 0
                @Action mutating func count() throws { try add(); try add() }
                private mutating func add() throws {
                    let amount = try #oneOf(0...2)
                    try #when(amount > 0)
                    value += amount
                }
            }
            """, file: "Counter.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let body = try #require(model.actions.first?.body)
        try #require(body.count == 6)
        guard case .pick(let first, _, _) = body[0], case .pick(let second, _, _) = body[3] else {
            Issue.record("Each call must make its own choice.")
            return
        }
        #expect(first != second)
        let module = try model.exported()
        #expect(module.tla.contains("amount2"))
    }

    @Test func checkingAnUnusedHelperDoesNotTurnItIntoAnAction() throws {
        let result = Gate.check(source: """
            @TLAModel struct M {
                private(set) var a = 0
                private mutating func bump() { a += 1 }
            }
            """, file: "M.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        #expect(model.actions.isEmpty)
    }

    @Test func anEmptyMethodStillEvaluatesItsArgument() throws {
        let result = Gate.check(source: """
            @TLAModel struct Empty {
                private(set) var value = 0
                private func ignore(_ argument: Int) {}
                @Action mutating func send() { ignore(1 / value) }
            }
            """, file: "Empty.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        #expect(try model.exported().tla.contains("send_defined == value /= 0"))
    }

    @Test func aMethodNamedAssertPerformsItsWrite() throws {
        let result = Gate.check(source: """
            @TLAModel struct Shadow {
                private(set) var value = 0
                private mutating func assert(_ test: Bool) { value = test ? 1 : 2 }
                @Action mutating func mutate() { assert(false) }
            }
            """, file: "Shadow.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let tla = try model.exported().tla
        #expect(tla.contains("value' = (IF test THEN 1 ELSE 2)"))
        #expect(!tla.contains("mutate_defined == FALSE"))
    }

    @Test(arguments: [
        "private mutating func change() { change() }",
        "private mutating func change() { other() }; private mutating func other() { change() }",
        "private mutating func change() { value = callerLocal }",
        "private mutating func change(_ x: Int = 0) { value = x }",
        "private mutating func change() { value = 1 }; private mutating func bad() { value = missing }",
        "mutating func change() { value = 1 }"
    ])
    func invalidMutationsAreRefusedEvenInUnusedHelpers(_ helper: String) {
        let result = Gate.check(source: """
            @TLAModel struct Counter {
                private(set) var value = 0
                @Action mutating func reset() { let callerLocal = 0; change() }
                \(helper)
            }
            """, file: "Counter.swift")
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
    }

    @Test func bothJugModelsExportTheHelpersAsPartOfTheCallingTurn() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Examples/Sources/UpstreamPorts/DieHard")
        for (file, actions) in [("DieHardest", ["nextInterleaved"]), ("DieHardestParallel", ["nextParallel", "nextParallelFreeze"])] {
            let path = folder.appendingPathComponent(file + ".swift")
            let result = Gate.check(source: try String(contentsOf: path, encoding: .utf8), file: path.path)
            try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
            let model = try #require(result.models.first)
            #expect(model.actions.map(\.name.swift) == actions)
            let module = try model.exported()
            #expect(module.tla.contains("c1'"))
            #expect(module.tla.contains("c2'"))
        }
    }
}
