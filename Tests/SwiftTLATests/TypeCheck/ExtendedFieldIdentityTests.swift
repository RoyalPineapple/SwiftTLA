import Foundation
import SwiftSyntax
import SwiftTLA
import Testing
import UpstreamParity
@testable import SwiftTLACompiler

extension ExecutableFieldIdentityTests {
    @Test("The live macro agrees with nested arithmetic, comparisons, lazy reads and the first reached failure")
    func nestedOperandClient() throws {
        let run = try runExternalGeneratedConsumer(files: [
            ("Model.swift", NestedFieldIdentityFixtures.model),
            ("Client.swift", NestedFieldIdentityFixtures.client)
        ])
        try #require(run.status == 0, "\(run.output)")
        #expect(run.output.contains("Nested operands matched two starts, six commits, and four first failures"))
    }

    @Test("The live macro removes and appends the selected values and rolls back both after overflow",
          arguments: [false, true])
    func removalAndAppendClient(hostile: Bool) throws {
        let fixture = CollectionFieldIdentityFixtures.self
        var sources = [("Model.swift", fixture.model), ("Client.swift", fixture.client)]
        if hostile { sources.append(("Overloads.swift", fixture.overloads)) }
        let run = try runExternalGeneratedConsumer(files: sources)
        try #require(run.status == 0, "\(run.output)")
        let expected = hostile ? "host [1, 4] [2, 2, 42]" : "host [4] [2, 2, 2]"
        #expect(run.output.split(whereSeparator: \.isNewline).map(String.init) == [
            expected, "Collection outcomes matched two starts, four commits, and four rollbacks"
        ])
    }

    @Test("A nested or staged operation rejects both the replacement token and its matching same-type metatype")
    func extendedPairedMutants() throws {
        let nested = NestedFieldIdentityFixtures.self
        let collections = CollectionFieldIdentityFixtures.self
        let cases = [
            (nested.model, nested.modelName, [
                PairedOperandMutation(action: "combine", operation: "_nativeFieldAdd", original: "delta", substitute: "divisor"),
                PairedOperandMutation(action: "compare", operation: "_nativeFieldGreater", original: "y", substitute: "delta")
            ]),
            (collections.model, collections.modelName, [
                PairedOperandMutation(action: "removeMember", operation: "_nativeStageFieldMutation",
                                      original: "cursor", substitute: "spare"),
                PairedOperandMutation(action: "appendValue", operation: "_nativeStageFieldMutation",
                                      original: "_write0", substitute: "spare")
            ])
        ]
        for (authored, name, mutations) in cases {
            let model = try CompiledModel(source: authored, declarationNamed: name)
            let source = try expandedModel(authored)
            let baseline = try compileExpansion(source)
            try #require(baseline.status == 0, "\(baseline.output)")
            for mutation in mutations {
                let action = try #require(model.program.layout.actions.first { $0.declaration.name == mutation.action })
                let uses = try stepUses(named: "_step\(action.id.ordinal)", in: source, modelName: name)
                let original = try token(mutation.original, in: model)
                let substitute = try token(mutation.substitute, in: model)
                let capture = try #require(
                    uses.initializers[substitute]?.as(FunctionCallExprSyntax.self),
                    "The alternate operand must already be a real capture"
                )
                let marker = try #require(capture.arguments.last?.expression.trimmedDescription)
                try #require(marker.hasSuffix(".self"))
                let alternateOrigin = "SwiftTLA._NativeEntry<\(marker.dropLast(".self".count))>.self"
                let calls = uses.calls[mutation.operation, default: []].filter {
                    $0.arguments.contains { $0.expression.trimmedDescription == original }
                }
                try #require(calls.count == 1, "\(mutation.action): expected one \(mutation.operation) on \(original)")
                let arguments = Array(calls[0].arguments)
                let index = try #require(arguments.firstIndex { $0.expression.trimmedDescription == original })
                try #require(index + 1 < arguments.count && arguments[index + 1].label?.text == "from")
                let retagged = replacing(arguments[index + 1].expression, with: alternateOrigin, in: source)
                let changed = replacing(arguments[index].expression, with: substitute, in: retagged)
                let rejected = try compileExpansion(changed)
                #expect(rejected.status != 0, "\(mutation.action)\n\(rejected.output)")
                #expect(rejected.output.contains("error:") && rejected.output.contains(mutation.operation), "\(rejected.output)")
            }
        }
    }

    @Test("Collection writes stage their member, publish directly once, and share the step with checking")
    func extendedInPlacePaths() throws {
        let fixture = CollectionFieldIdentityFixtures.self
        let model = try CompiledModel(source: fixture.model, declarationNamed: fixture.modelName)
        let machine = try #require(
            try model.nativeMembers().compactMap { $0.as(StructDeclSyntax.self) }.first { $0.name.text == "Machine" }
        )
        let methods = machine.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        let dispatch = try #require(methods.first { $0.name.text == "_commitSelected" }).trimmedDescription
        for (label, fieldName, operation) in [
            ("removeMember", "members", "_NativeFieldSetRemoval"),
            ("appendValue", "values", "_NativeFieldSequenceAppend"),
            ("removeThenFail", "members", "_NativeFieldSetRemoval"),
            ("appendThenFail", "values", "_NativeFieldSequenceAppend")
        ] {
            let action = try #require(model.program.layout.actions.first { $0.declaration.name == label })
            let field = try #require(model.program.layout.variables.first { $0.declaration.name == fieldName })
            let stepName = "_step\(action.id.ordinal)"
            let step = try #require(methods.first { $0.name.text == stepName })
            let visit = try #require(methods.first { $0.name.text == "_visitSuccessors\(action.id.ordinal)" })
            let uses = IdentityStepSites(viewMode: .sourceAccurate)
            uses.walk(step)
            #expect(uses.calls["_nativeStageFieldMutation"]?.count == 1, "\(label)")
            #expect(uses.calls["_nativePublishFieldMutation"]?.count == 1, "\(label)")
            #expect(uses.initializers["_entry\(field.id.ordinal)"] == nil, "\(label)")
            #expect(machine.trimmedDescription.contains("typealias Mutation = SwiftTLA.\(operation)<"), "\(label)")
            #expect(dispatch.contains("Self.\(stepName)(&_execution._state"), "\(label)")
            #expect(visit.trimmedDescription.contains("Self.\(stepName)(&_typedState"), "\(label)")
        }
    }

    private struct PairedOperandMutation {
        let action: String
        let operation: String
        let original: String
        let substitute: String
    }
}
