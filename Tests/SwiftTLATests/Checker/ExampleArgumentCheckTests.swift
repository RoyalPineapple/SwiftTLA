import Foundation
import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLACompiler

/// Collects every declaration that carries `@TLAModel`, nested ones included. A model with members has no actions of its
/// own to compile alone: its members are collected instead.
private final class ModelDeclarations: SyntaxVisitor {
    var enums: [EnumDeclSyntax] = []
    var structs: [StructDeclSyntax] = []

    private func isModel(_ attributes: AttributeListSyntax) -> Bool {
        attributes.contains { $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "TLAModel" }
    }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        if isModel(node.attributes) { enums.append(node) }
        return .visitChildren
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        if isModel(node.attributes), !WiredSystemSyntax.recognizes(node) { structs.append(node) }
        return .visitChildren
    }
}

/// An example application sends actions to a machine made with a configuration far larger than any checked one.
/// Its argument checks must not depend on the size of the configuration.
struct ExampleArgumentCheckTests {
    private struct ExampleModel {
        let name: String
        let file: URL
        /// The compiler's report, or the reason the model does not compile from its source.
        let report: Result<MachineExecutionReport, any Error>
    }

    /// Every `@TLAModel` in the example package's sources, found by listing the directories.
    private static func exampleModels() throws -> [ExampleModel] {
        let root = packageRoot()
        let sources = root.appendingPathComponent("Examples/ApplePlatformExamples/Sources")
        var models: [ExampleModel] = []
        for target in try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
            .sorted(by: { $0.path < $1.path }) {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            for file in try FileManager.default.contentsOfDirectory(at: target, includingPropertiesForKeys: nil)
                .sorted(by: { $0.path < $1.path }) where file.pathExtension == "swift" {
                let declarations = ModelDeclarations(viewMode: .sourceAccurate)
                declarations.walk(Parser.parse(source: try String(contentsOf: file, encoding: .utf8)))
                models += declarations.enums.map { model in
                    ExampleModel(name: model.name.text, file: file,
                                 report: Result { try CompiledModel(declaration: model, fileName: file.path).executionReport })
                }
                models += declarations.structs.map { model in
                    ExampleModel(name: model.name.text, file: file,
                                 report: Result { try CompiledModel(declaration: model, fileName: file.path).executionReport })
                }
            }
        }
        return models
    }

    @Test("no example model's argument check builds the argument's domain")
    func exampleArgumentChecksBuildNoDomain() throws {
        let models = try Self.exampleModels()
        // The listing finds the models the example applications run. A new example needs no line here.
        let names = Set(models.map(\.name))
        #expect(names.isSuperset(of: ["CameraWorkflow", "Central", "Device", "SortedMerge"]), "\(names.sorted())")
        for model in models {
            let place = "\(model.name) in \(model.file.lastPathComponent)"
            switch model.report {
            case .failure(let error):
                Issue.record("\(place) does not compile from its source, so its argument checks are unknown: \(error)")
            case .success(let report):
                #expect(!report.actions.isEmpty, "\(place) has no action")
                for action in report.actions {
                    #expect(action.argumentChecksEnumeratingDomain.isEmpty,
                            "\(place): send(.\(action.name)) builds the whole domain of \(action.argumentChecksEnumeratingDomain)")
                }
            }
        }
        // The camera's clip result is a record over a range the application sets to `Int.max`.
        let camera = try #require(models.first { $0.name == "CameraWorkflow" }).report.get()
        #expect(Set(camera.actions.map(\.name)).isSuperset(of: ["writerFinished", "saveCompleted", "discardCompleted", "preview"]))
    }
}
