import SwiftTLACompilerSupport
import Testing
import SwiftParser
import SwiftSyntax
import SwiftBasicFormat
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

struct CandidateTraversalTests {
    @Test("Checked enum views retain token boundaries in nested candidate continuations")
    func formatsNestedCheckedViews() throws {
        let compilation = try TLASpec("CheckedCandidate") { Var("value", 0) }.compile()
        let types = SourceTypeResolver(metadata: .init(enums: [
            .init(typeName: "Member", cases: [(name: "one", value: .int(1)), (name: "two", value: .int(2))])
        ]))
        let program = try CompiledProgram(inputs: types.resolve(in: compilation))
        let emitter = NativeSwiftEmitter(model: try MacroCompilation(program: program, surface: GeneratedSurface(typeName: "CheckedCandidate")))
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
        #expect(successors.map { $0.machine.state.first * 10 + $0.machine.state.second } == [11, 12, 22])
        #expect(successors.allSatisfy { $0.machine.state.previous == 0 })
        #expect(machine.state.first == 0)
        var context = CheckingContext(registers: try machine.initialCheckingRegisters())
        let checking = try machine.successors(checking: &context)
        #expect(checking.map { $0.machine.snapshot } == successors.map { $0.machine.snapshot })
        let selected = try #require(successors.last?.machine)
        #expect(try selected.successors().allSatisfy { $0.machine.state.previous == 2 })
    }

}
