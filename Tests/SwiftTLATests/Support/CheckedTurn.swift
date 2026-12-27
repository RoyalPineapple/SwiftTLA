import Foundation
import SwiftTLA
import SwiftTLACheckedModel
import struct SwiftTLACheckedModel.Model
import SwiftTLACompilerSupport
import SwiftTLAExport
import SwiftTLAGateCore
import Testing
import TLAPlusParser
import TLAPlusSyntax
import UpstreamParity

func checkedModel(source: String, declaration: String, file: String = "Model.swift", values: [String: String] = [:]) throws -> Model {
    try checkedDeclaration(source: source, declaration: declaration, file: file, values: values).model
}

private func checkedDeclaration(
    source: String, declaration: String, file: String, values: [String: String]
) throws -> (model: Model, record: Gate.Record) {
    let result = Gate.check(source: source, file: file, values: values)
    try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
    let matches = result.declarations.filter { $0.record.name == declaration }
    try #require(matches.count == 1)
    return try #require(matches.first)
}

/// The gate's messages for a model it must refuse, such as one that says no after a write.
func gateRefusals(source: String, file: String = "Model.swift") -> [String] {
    Gate.check(source: source, file: file).diagnostics.map(\.message)
}

/// Formal turn controls use the same checked file as the native model.
struct CheckedTurn {
    let checked: Model
    let exported: ExportedModule
    let bundle: TLAModuleBundle
    private let parsed: TLAPlusSyntax.SourceFileSyntax

    init<Machine: StateMachine>(machine: Machine.Type, in file: String) throws {
        let source = try String(contentsOf: testSourceFile(file), encoding: .utf8)
        try self.init(source: source, declaration: machine._modelDeclarationName, file: file,
            identity: CompilationIdentity(value: machine._compilationIdentity))
    }

    init<Model>(model: Model.Type, in file: String) throws {
        let source = try String(contentsOf: testSourceFile(file), encoding: .utf8)
        try self.init(source: source, declaration: String(describing: model), file: file)
    }

    init(source: String, declaration: String, file: String = "Model.swift", identity: CompilationIdentity? = nil,
         values: [String: String] = [:]) throws {
        let match = try checkedDeclaration(source: source, declaration: declaration, file: file, values: values)
        checked = match.model
        exported = try checked.exportedForComparison()
        // Inline fixtures have no native machine. Their checked declaration owns the
        // generated module, including its integer encoding and probe dependencies.
        let owner = identity ?? CompilationIdentity(value: match.record.digest)
        bundle = try exported.comparisonBundle(checking: [], checkDeadlock: false, identity: owner)
        // Debug TLAPlusParser stops at 20 nested expressions. Keep deep guard
        // tests on the compiler stack and parse each checked module only once.
        let source = bundle.tla
        parsed = try AuthoredSwiftSource.withCompilerStack {
            var parser = TLAPlusParser.Parser(source, maximumNestingLevel: AuthoredSwiftSource.maximumNestingLevel)
            return TLAPlusSyntax.SourceFileSyntax.parse(from: &parser)
        }
    }

    private func identifier(_ name: String) throws -> TLAName {
        if name == "Terminating", let terminal = exported.identifiers.terminating { return terminal }
        let matches = exported.identifiers.actions.filter { $0.value == name }
        try #require(matches.count == 1)
        return try #require(matches.first).key
    }

    func action(_ name: String) throws -> String { try identifier(name).text }

    func definition(_ name: String) throws -> String {
        try expression(name).trimmedDescription
    }

    func expression(_ name: String) throws -> ExprSyntax {
        try #require(!parsed.hasError)
        let definitions = parsed.module.units.compactMap { $0.as(OperatorDeclSyntax.self) }.filter { $0.definedName == name }
        try #require(definitions.count == 1, "Expected one definition of \(name)")
        return try #require(definitions.first).body
    }

    /// The arithmetic sites in the straight-line test fixtures, operands before their parent.
    func arithmetic(_ name: String) throws -> [Op] {
        let action = try #require(checked.actions.first { $0.name.swift == name })
        var operations: [Op] = []
        func visit(_ value: SwiftTLACheckedModel.Expr) {
            value.children.forEach(visit)
            guard case .apply(let operation, _) = value.kind else { return }
            switch operation {
            case .intAdd, .intSubtract, .intMultiply, .intDivide, .intRemainder, .intNegate: operations.append(operation)
            default: break
            }
        }
        action.body.flatMap(\.expressions).forEach(visit)
        return operations
    }

    func safety(_ name: String) throws -> String {
        try exported.checks.actionSafety[identifier(name)]?.text ?? "TRUE"
    }

    func failure(_ name: String) throws -> String {
        let id = try identifier(name)
        return try #require(exported.checks.actionFailure[id]).text
    }

    func choiceFailures(_ name: String) throws -> String {
        let id = try identifier(name)
        return try #require(exported.checks.choiceFailures[id]).text
    }

    func sites(_ name: String) throws -> String {
        let id = try identifier(name)
        return try #require(exported.checks.actionSites[id]).text
    }

    func before(_ name: String) throws -> String {
        let id = try identifier(name)
        return try #require(exported.checks.actionBefore[id]).text
    }
}
