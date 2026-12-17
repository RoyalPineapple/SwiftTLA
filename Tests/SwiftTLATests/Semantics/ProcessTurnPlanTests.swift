import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftTLAModelExpansion
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// The plan compares the control edge of each authored call with the control the returned program reads and writes.
struct ProcessTurnPlanTests {
    /// `TypedCustomerTurn` runs `collect`, then `finish`, then stops at `Done`.
    private struct Turns {
        let compilation: MacroCompilation
        let storage: IRProgram.Storage

        init() throws {
            try self.init(source: String(contentsOf: testSourceFile("TypedProcessTransitionFixtures.swift"), encoding: .utf8),
                name: "TypedCustomerTurn")
        }

        init(source: String, name: String) throws {
            let declaration = try #require(Parser.parse(source: source).statements
                .compactMap { $0.item.as(StructDeclSyntax.self) }.first { $0.name.text == name })
            let verified = try ModelSourceCompiler.parseAndVerifyRetainingSpecification(declaration)
            compilation = verified.model
            let inputs = try SourceTypeResolver().resolve(in: verified.specification)
            var checker = try TypeChecker(inputs: inputs)
            storage = try specialize(checker.checkProgram(), inputs: inputs)
        }

        func plan(replacing expression: IRExpr? = nil, with replacement: IRExpr? = nil) throws
            -> [ActionID: NativeProcessTransitionPlan.Edge] {
            var altered = storage
            if let expression, let replacement {
                var count = 0
                altered.behavior = storage.behavior.map { root in
                    guard root.hasSameOccurrence(as: expression) else { return root }
                    count += 1
                    return replacement
                }
                try #require(count == 1)
            }
            return try NativeProcessTransitionPlan.resolve(program: IRProgram(sealing: altered),
                surface: compilation.surface, api: compilation.api)
        }

        func action(_ name: String) throws -> CompiledAction {
            try #require(storage.behavior.actions.first { $0.declaration.name == name })
        }

        func location(_ name: String) throws -> ControlLocationID {
            try #require(storage.layout.controlLocations.first { $0.sourceName == name }).id
        }

        func variable(_ name: String) throws -> VariableID {
            try #require(storage.layout.variables.first { $0.declaration.name == name }).id
        }

        func counter() throws -> VariableID {
            try #require(storage.layout.variables.first { !$0.exposesPublicState }).id
        }

        /// The guards and the assigned or bound values of a straight-line body, in order.
        func operands(of action: CompiledAction) -> (guards: [IRExpr], writes: [(target: VariableID?, value: IRExpr)]) {
            var pending = [action.body]
            var guards: [IRExpr] = []
            var writes: [(target: VariableID?, value: IRExpr)] = []
            while let node = pending.popLast() {
                switch node {
                case .and(let left, let right): pending += [right, left]
                case .guard_(let predicate): guards.append(predicate)
                case .assign(let target, let value): writes.append((target, value))
                case .define(let definition, let value, let body):
                    writes.append((definition.target, value))
                    pending.append(body)
                case .unchanged: break
                case .or, .ifElse, .existsAction: Issue.record("Expected a straight-line turn")
                }
            }
            return (guards, writes)
        }
    }

    private func expectMismatch(_ actual: String, _ plan: () throws -> [ActionID: NativeProcessTransitionPlan.Edge]) {
        do {
            let edges = try plan()
            Issue.record("Accepted a turn with a different control edge: \(edges.count) turns")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .compilationIdentityMismatch)
            #expect(diagnostic.path == "native.process.collect")
            #expect(diagnostic.actual == actual)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("Each authored call leads from its own location to the next call or to the exit")
    func authoredEdges() throws {
        let turns = try Turns()
        let plan = try turns.plan()
        #expect(plan.count == 2)
        let collect = try #require(plan[try turns.action("collect").id])
        let finish = try #require(plan[try turns.action("finish").id])
        #expect(try collect.from == turns.location("collect"))
        #expect(try collect.to == turns.location("finish"))
        #expect(try collect.writtenFields == [turns.variable("trail"), turns.variable("receipt")])
        #expect(try finish.from == turns.location("finish"))
        #expect(try finish.to == turns.location("Done"))
        #expect(try finish.writtenFields == [turns.variable("trail")])
    }

    @Test("The payload of a turn holds its field writes, without the entry guard and the control write")
    func payloadWithoutControl() throws {
        let turns = try Turns()
        let plan = try turns.plan()
        let expected = try ["collect": [turns.variable("trail"), turns.variable("receipt")], "finish": [turns.variable("trail")]]
        for (name, fields) in expected {
            let action = try turns.action(name)
            let payload = try #require(plan[action.id]).payload
            let targets = payload.compactMap(\.writeTarget)
            #expect(targets.count == fields.count)
            #expect(Set(targets) == Set(fields))
            // A turn can keep other guards, such as a constant TRUE.
            let entry = try #require(turns.operands(of: action).guards.first)
            let keepsEntry = payload.contains { step in
                guard case .predicate(let guardValue, _) = step else { return false }
                return guardValue.hasSameOccurrence(as: entry)
            }
            #expect(!keepsEntry)
        }
    }

    @Test("A turn that enters at another call's location is rejected")
    func wrongEntry() throws {
        let turns = try Turns()
        let entry = try #require(turns.operands(of: turns.action("collect")).guards.first)
        try #require(entry.operation == .equal && entry.children.count == 2)
        let other = IRExpr(operation: .controlLocation(try turns.location("finish")),
            resultType: entry.children[1].resultType, children: [])
        let wrong = IRExpr(operation: .equal, resultType: entry.resultType, children: [entry.children[0], other])
        expectMismatch("the returned entry guard does not read the authored control location") {
            try turns.plan(replacing: entry, with: wrong)
        }
    }

    @Test("A turn that skips the next authored call is rejected")
    func wrongDestination() throws {
        let turns = try Turns()
        let counter = try turns.counter()
        let destination = try #require(turns.operands(of: turns.action("collect")).writes.first { $0.target == counter }).value
        let exit = IRExpr(operation: .controlLocation(try turns.location("Done")), resultType: destination.resultType, children: [])
        expectMismatch("the returned control write does not advance to the next authored call or exit") {
            try turns.plan(replacing: destination, with: exit)
        }
    }

    @Test("A turn whose payload reads the process control takes the ordinary route")
    func payloadReadsControl() throws {
        let turns = try Turns()
        let collect = turns.operands(of: try turns.action("collect"))
        let entry = try #require(collect.guards.first)
        let written = try #require(collect.writes.first { $0.value.operation == .value(.integer(19)) }).value
        let other = IRExpr(operation: .value(.integer(20)), resultType: .int, children: [])
        let dependent = IRExpr(operation: .ifThenElse, resultType: .int, children: [
            IRExpr(operation: .equal, resultType: entry.resultType, children: entry.children), written, other
        ])
        #expect(try turns.plan(replacing: written, with: dependent).isEmpty)
    }

    @Test("A turn whose payload asks whether an action is enabled takes the ordinary route")
    func payloadReadsEnabledness() throws {
        let turns = try Turns()
        let written = try #require(turns.operands(of: turns.action("collect")).writes
            .first { $0.value.operation == .value(.integer(19)) }).value
        let other = IRExpr(operation: .value(.integer(20)), resultType: .int, children: [])
        let enabled = IRExpr(operation: .enabledAction(try turns.action("finish").id), resultType: .bool, children: [])
        let dependent = IRExpr(operation: .ifThenElse, resultType: .int, children: [enabled, written, other])
        #expect(try turns.plan(replacing: written, with: dependent).isEmpty)
    }

    /// Swift could fold a guard on a value bound to a literal, so a turn with such a guard is not one straight body.
    @Test("A turn without a one-body form takes the ordinary route")
    func payloadWithoutOneBodyForm() throws {
        let turns = try Turns()
        let trail = try turns.variable("trail")
        let collect = turns.operands(of: try turns.action("collect"))
        let constant = try #require(collect.guards.first { $0.booleanConstant == true })
        // `collect` binds 19 and commits the bound value to `trail`.
        let committed = try #require(collect.writes.first { write in
            guard write.target == trail, case .boundValue = write.value.operation else { return false }
            return true
        }).value
        let dependent = IRExpr(operation: .equal, resultType: .bool, children: [
            IRExpr(operation: committed.operation, resultType: .int, children: []),
            IRExpr(operation: .value(.integer(19)), resultType: .int, children: [])
        ])
        #expect(try turns.plan(replacing: constant, with: dependent).isEmpty)
    }

    @Test("A field assigned to itself is a write of the turn")
    func selfAssignmentIsWritten() throws {
        let turns = try Turns(source: SelfAssignmentTurnFixtures.model, name: SelfAssignmentTurnFixtures.modelName)
        let plan = try turns.plan()
        #expect(plan.count == 2)
        let trail = try turns.variable("trail")
        let keep = try #require(plan[try turns.action("keep").id])
        let stamp = try #require(plan[try turns.action("stamp").id])
        #expect(keep.writtenFields == [trail])
        #expect(try stamp.writtenFields == [trail, turns.variable("receipt")])
    }

    @Test("A returned assignment of the entry value itself leaves the field out of the turn's writes")
    func returnedEntryValueIsNotWritten() throws {
        let turns = try Turns()
        let trail = try turns.variable("trail")
        let finish = try turns.action("finish")
        let committed = try #require(turns.operands(of: finish).writes.first { write in
            guard write.target == trail, case .boundValue = write.value.operation else { return false }
            return true
        }).value
        let entryValue = IRExpr(operation: .stateVariable(trail), resultType: .int, children: [])
        let plan = try turns.plan(replacing: committed, with: entryValue)
        #expect(plan.count == 2)
        let edge = try #require(plan[finish.id])
        #expect(edge.writtenFields.isEmpty)
    }

    @Test("A turn that assigns a field to itself compiles and commits that field unchanged")
    func selfAssignmentClient() throws {
        let file = Parser.parse(source: SelfAssignmentTurnFixtures.model)
        let context = BasicMacroExpansionContext(expansionDiscriminator: "__macro_local_", sourceFiles: [
            file: .init(moduleName: "GeneratedConsumer", fullFilePath: "Model.swift")
        ])
        var source = try MacroExpansionHost.expandEngineModel(file, in: context)
        try #require(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
        // Replace the authored statements only. The generated machine does not call these methods.
        for name in ["keep", "stamp"] {
            let model = try #require(Parser.parse(source: source).statements.compactMap { $0.item.as(StructDeclSyntax.self) }
                .first { $0.name.text == SelfAssignmentTurnFixtures.modelName })
            // The expansion adds another member of the same name; only the authored one assigns the field to itself.
            let statements = model.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
                .filter { $0.name.text == name }.compactMap { $0.body?.statements.last }
                .filter { $0.trimmedDescription == "trail = trail" }
            try #require(statements.count == 1)
            let statement = statements[0]
            var bytes = Array(source.utf8)
            let start = statement.positionAfterSkippingLeadingTrivia.utf8Offset
            bytes.replaceSubrange(start..<statement.endPositionBeforeTrailingTrivia.utf8Offset, with: "_ = trail".utf8)
            source = String(decoding: bytes, as: UTF8.self)
        }
        let result = try runExternalGeneratedConsumer(files: [
            ("Model.swift", source), ("Client.swift", SelfAssignmentTurnFixtures.client)
        ])
        try #require(result.status == 0, "\(result.output)")
        #expect(result.output.contains("keep and stamp each committed once and left trail at 5"))
    }
}
