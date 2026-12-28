import SwiftTLACompilerSupport
import Testing
import SwiftParser
import SwiftSyntax
import SwiftBasicFormat
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct CandidateTraversalTests {
    @Test("Checked enum views retain token boundaries in nested candidate continuations")
    func formatsNestedCheckedViews() throws {
        // The view's conversion needs no state; a model with no state and no steps needs no authored struct.
        let compilation = try TLASpec(name: "CheckedCandidate", variables: [], actions: [], invariants: []).compile()
        let types = SourceTypeResolver(metadata: .init(enums: [
            .init(typeName: "Member", cases: [(name: "one", value: .int(1)), (name: "two", value: .int(2))])
        ]))
        let program = try IRProgram(inputs: types.resolve(in: compilation))
        let emitter = SwiftEmitter(model: try MacroCompilation(program: program, surface: GeneratedSurface(typeName: "CheckedCandidate")))
        let view = try emitter.checkedView("member", from: .int, to: .named("Member"))
        let conversions = try emitter.sharedHelperDeclarations().compactMap { $0.as(FunctionDeclSyntax.self) }
        let conversion = try #require(conversions.first { view.contains("CheckedCandidate." + $0.name.text + "(member)") })
        let switchBody = try #require(conversion.body?.statements.first?.item.as(ExpressionStmtSyntax.self)?.expression.as(SwitchExprSyntax.self))
        #expect(switchBody.cases.count == 3)
        let source = "\(conversion)\nvisit { outer in\nvisit { inner in\nlet checked = \(view)\n}\n}"
        let formatted = Parser.parse(source: source).formatted().description
        #expect(!formatted.contains("inswitch"))
        #expect(!Parser.parse(source: formatted).hasError)
    }

    @Test("Generated choices finish each candidate before advancing the outer choice")
    func visitsCandidatesInOrder() throws {
        let machine = try OrderedCandidateChoices.Machine.makeMachine()
        let successors = try machine.successors()
        // Candidates run in hash order (only CHOOSE and replay sort), so the claim is the nesting: each outer
        // candidate's inner choices all come out before the next outer candidate starts.
        let pairs = successors.map { $0.machine.state.first * 10 + $0.machine.state.second }
        #expect(pairs.sorted() == [11, 12, 22])
        let outer = successors.map(\.machine.state.first)
        #expect(zip(outer, outer.dropFirst()).filter { $0 != $1 }.count == 1, "\(pairs)")
        #expect(successors.allSatisfy { $0.machine.state.previous == 0 })
        #expect(machine.state.first == 0)
        var checking: [OrderedCandidateChoices.Machine] = []
        try machine.visitOutcomes(for: nil) { outcome in
            if case .step(let step) = outcome { checking.append(step.successor) }
            return true
        }
        #expect(Set(checking.map { $0.snapshot }) == Set(successors.map { $0.machine.snapshot }))
        #expect(checking.count == successors.count)
        let selected = try #require(successors.first { $0.machine.state.first == 2 }?.machine)
        #expect(try selected.successors().allSatisfy { $0.machine.state.previous == 2 })
    }

}
