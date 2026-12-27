import Foundation
import SwiftSyntax
import Testing
@testable import SwiftTLACompiler

struct GeneratedValidationReplyContractTests {
    @Test func returningActionsRecordTheReplyWithinTheSingleValidationVisit() throws {
        let walk = try validationWalk(of: "ReductionConfiguredLeaf")
        let inventory = Inventory(in: walk)
        let outcomes = try #require(inventory.calls["_visitOutcomes"])
        try #require(outcomes.count == 1)
        let outcome = try #require(outcomes.first)
        #expect(inventory.calls["_visitSuccessors"] == nil)

        let recorder = try #require(inventory.bindings["_recordReply"])
        #expect(recorder.initializer?.value.trimmedDescription == "context?._linkedReplyRecorder")
        let borrow = try #require(outcome.arguments.first { $0.label?.text == "checking" })
        #expect(borrow.expression.is(InOutExprSyntax.self))
        #expect(borrow.expression.trimmedDescription == "&context")
        #expect(recorder.position < borrow.position)

        #expect(outcome.arguments.contains { $0.label?.text == "onAlternativeFailure" })
        let closure = try #require(outcome.trailingClosure)
        let body = Inventory(in: closure)
        let notifications = try #require(body.calls["_recordReply?"])
        let visits = try #require(body.calls["visit"])
        try #require(notifications.count == 1 && visits.count == 1)
        let notification = try #require(notifications.first)
        let visit = try #require(visits.first)
        #expect(notification.arguments.first?.expression.trimmedDescription == "reply")
        #expect(notification.position < visit.position)
    }

    @Test func plainActionsKeepTheSnapshotOnlyValidationVisit() throws {
        let walk = try validationWalk(of: "ReductionScalar")
        let inventory = Inventory(in: walk)
        let successors = try #require(inventory.calls["_visitSuccessors"])
        try #require(successors.count == 1)
        #expect(inventory.calls["_visitOutcomes"] == nil)
        #expect(inventory.bindings["_recordReply"] == nil)
        let successor = try #require(successors.first)
        #expect(successor.arguments.contains { $0.label?.text == "onAlternativeFailure" })
        let closure = try #require(successor.trailingClosure)
        #expect(Inventory(in: closure).calls["visit"]?.count == 1)
    }

    private func validationWalk(of name: String) throws -> CodeBlockSyntax {
        let fixture = testSourceFile("ReductionStateTests.swift")
        let source = try String(contentsOf: fixture, encoding: .utf8)
        let compiled = try CompiledModel(fixtureSource: source, declarationNamed: name, fileName: fixture.path)
        let members = try compiled.nativeMembers()
        let machine = try #require(members.compactMap { $0.as(StructDeclSyntax.self) }.first { $0.name.text == "Machine" })
        let methods = machine.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        let entry = try #require(methods.first { $0.name.text == "visitValidationOutcomes" })
        let entryBody = try #require(entry.body)
        #expect(Inventory(in: entryBody).calls["_visitSuccessors"]?.count == 1)
        let visitor = try #require(methods.first {
            $0.name.text == "_visitSuccessors" && $0.signature.parameterClause.parameters.contains {
                $0.firstName.text == "onEvaluationFailure"
            }
        })
        return try #require(visitor.body)
    }

    private final class Inventory: SyntaxVisitor {
        var calls: [String: [FunctionCallExprSyntax]] = [:]
        var bindings: [String: PatternBindingSyntax] = [:]

        init(in node: some SyntaxProtocol) {
            super.init(viewMode: .sourceAccurate)
            walk(node)
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            let name = node.calledExpression.tokens(viewMode: .sourceAccurate).map(\.text).joined()
            calls[name, default: []].append(node)
            return .visitChildren
        }

        override func visit(_ node: PatternBindingSyntax) -> SyntaxVisitorContinueKind {
            if let name = node.pattern.as(IdentifierPatternSyntax.self)?.identifier.text {
                bindings[name] = node
            }
            return .visitChildren
        }
    }
}
