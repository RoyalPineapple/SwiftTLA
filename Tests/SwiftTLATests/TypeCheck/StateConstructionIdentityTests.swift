import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import Testing
@testable import SwiftTLACompiler

struct StateConstructionIdentityTests {
    @Test("The general successor publishes every unchanged field, including hidden storage and optional nil")
    func preservesCompleteState() throws {
        let starts = try StateConstructionIdentityModel.Machine.initialMachines()
        var machine = try #require(starts.first)
        try #require(starts.count == 1)
        #expect(machine.state.status == .ready)
        #expect(machine.state.absent == nil)

        try machine.send(.choose)
        #expect(machine.state.changed == 2)
        #expect(machine.state.untouched == 8)
        #expect(machine.state.decoy == 30)
        #expect(machine.state.status == nil)
        #expect(machine.state.absent == nil)

        let projected = try machine.formalProjection(of: machine.snapshot)
        let control = try #require(TLAStateProjection.Token(validating: "control"))
        let otherControl = try #require(TLAStateProjection.Token(validating: "otherControl"))
        let queue = try #require(TLAStateProjection.Token(validating: "queue"))
        #expect(projected.value(for: control) == .int(7))
        #expect(projected.value(for: otherControl) == .int(19))
        #expect(projected.value(for: queue) == .tuple([.int(3), .int(5)]))
    }

    @Test("The emitted constructors reject missing, duplicate and cross-wired inputs")
    func constructorMutations() throws {
        let file = testSourceFile("StateConstructionIdentityFixtures.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let model = try #require(Parser.parse(source: source).statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
        let compilation = try ModelSourceCompiler.parseAndVerify(model)
        let generated = try SwiftBackend.members(for: compilation)
        let machine = try #require(generated.compactMap { $0.as(StructDeclSyntax.self) }.first { $0.name.text == "Machine" })
        let emitter = SwiftEmitter(model: compilation)
        let slots = nativeVariableSlots(compilation.program.layout)
        let control = try #require(compilation.program.layout.variables.first { $0.declaration.name == "control" })
        let otherControl = try #require(compilation.program.layout.variables.first { $0.declaration.name == "otherControl" })
        let slot = try #require(slots[control.id])
        let otherSlot = try #require(slots[otherControl.id])

        try NativeStateConstruction.validate(machine.memberBlock.members.map(\.decl), using: emitter)
        let mutations: [(method: String, constructor: String, label: String, change: Mutation, diagnostic: String)] = [
            ("applying", "State", "untouched", .drop, "expected every public State field exactly once"),
            ("applying", "State", "untouched", .relabel("changed"), "expected every public State field exactly once"),
            ("applying", "State", "untouched", .replace("state.state.decoy"), "successor State field 'untouched'"),
            ("applying", "Snapshot", slot, .drop, "expected State and each hidden Snapshot field exactly once"),
            ("applying", "Snapshot", slot, .replace("state.\(otherSlot)"), "successor hidden field '\(slot)'"),
            ("_initialStates", "Snapshot", slot, .replace(otherSlot), "initial hidden field '\(slot)'")
        ]
        for (method, constructor, label, change, diagnostic) in mutations {
            let mutation = ConstructorMutation(method: method, constructor: constructor, label: label, change: change)
            let altered = try #require(mutation.rewrite(machine).as(StructDeclSyntax.self))
            try #require(mutation.count == 1)
            do {
                try NativeStateConstruction.validate(altered.memberBlock.members.map(\.decl), using: emitter)
                Issue.record("Accepted a constructor mutation in \(method) at \(label)")
            } catch let error as SourceParseDiagnostic {
                #expect(error.message.contains(diagnostic), "\(error)")
            }
        }
    }

    private enum Mutation {
        case drop
        case relabel(String)
        case replace(String)
    }

    private final class ConstructorMutation: SyntaxRewriter {
        let method: String
        let constructor: String
        let label: String
        let change: Mutation
        var count = 0
        private var insideMethod = false

        init(method: String, constructor: String, label: String, change: Mutation) {
            self.method = method
            self.constructor = constructor
            self.label = label
            self.change = change
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: FunctionDeclSyntax) -> DeclSyntax {
            let previous = insideMethod
            insideMethod = previous || node.name.text == method
            defer { insideMethod = previous }
            return super.visit(node)
        }

        override func visit(_ node: FunctionCallExprSyntax) -> ExprSyntax {
            guard insideMethod, node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == constructor,
                  let argument = node.arguments.firstIndex(where: { $0.label?.text == label }) else {
                return super.visit(node)
            }
            count += 1
            var arguments = node.arguments
            switch change {
            case .drop:
                arguments = LabeledExprListSyntax(arguments.indices.filter { $0 != argument }.map { arguments[$0] })
            case .relabel(let newLabel):
                arguments[argument].label = .identifier(newLabel)
            case .replace(let value):
                var sequence = arguments[argument].expression.as(SequenceExprSyntax.self)
                let expression = Parser.parse(source: value).statements.first!.item.as(ExprSyntax.self)!
                if let last = sequence?.elements.indices.last {
                    sequence?.elements[last] = expression
                    arguments[argument].expression = ExprSyntax(sequence!)
                } else {
                    arguments[argument].expression = expression
                }
            }
            return ExprSyntax(node.with(\.arguments, arguments))
        }
    }
}
