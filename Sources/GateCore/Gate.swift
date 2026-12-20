import SwiftOperators
import SwiftParser
import SwiftSyntax
import SwiftTLACheckedModel

/// The only place a model is accepted or refused.
///
/// Swift source goes in. For each `@TLAModel` struct, either a checked `Model` comes out or one
/// or more diagnostics do, each at the authored code it is about. The macro and the export
/// command both call this, so they cannot disagree about what the subset is.
public enum Gate {
    public struct Result: Sendable {
        public let models: [Model]
        public let diagnostics: [Diagnostic]
    }

    /// `values` gives a setting its value for this export, by name, as Swift text (`"3"`,
    /// `"[.a, .b]"`). How values are passed is provisional; nothing else depends on it.
    public static func check(source: String, file: String, values: [String: String] = [:]) -> Result {
        check(sources: [(file, source)], values: values)
    }

    /// Resolve file-level declarations in the target before reading any model body.
    public static func check(sources: [(file: String, source: String)], values: [String: String] = [:]) -> Result {
        var trees: [(file: String, tree: SourceFileSyntax)] = []
        var locations: [String: SourceLocationConverter] = [:]
        var files: [SyntaxIdentifier: String] = [:]
        var shared: [EnumDeclSyntax] = []
        var plain: [StructDeclSyntax] = []
        var diagnostics: [Diagnostic] = []
        for (file, source) in sources {
            let parsed = Parser.parse(source: source)
            let folded = OperatorTable.standardOperators.foldAll(parsed) { _ in }
            let tree = folded.as(SourceFileSyntax.self) ?? parsed
            let converter = SourceLocationConverter(fileName: file, tree: tree)
            trees.append((file, tree))
            locations[file] = converter
            files[tree.id] = file
            shared += tree.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
            let structs = tree.statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            plain += structs.filter { !$0.attributes.has(Vocabulary.model) }
            var world = ClosedWorld(file: file, hasModel: structs.contains { $0.attributes.has(Vocabulary.model) })
            world.scan(tree)
            diagnostics += world.refusals.map { Diagnostic($0, converter) }
        }
        guard diagnostics.isEmpty else { return Result(models: [], diagnostics: diagnostics) }
        // A model is read after the models it holds, so it can carry their reading in. Models
        // are reported in the order written.
        var waiting: [(file: String, declaration: StructDeclSyntax)] = []
        for (file, tree) in trees {
            for item in tree.statements {
                guard let declaration = item.item.as(StructDeclSyntax.self), declaration.attributes.has(Vocabulary.model) else { continue }
                waiting.append((file, declaration))
            }
        }
        let order = waiting.map(\.declaration.id)
        var read: [SyntaxIdentifier: Model] = [:]
        var members: [String: Member] = [:]
        var targets: [String: Model] = [:]
        var done: Set<String> = []
        while !waiting.isEmpty {
            let names = Set(waiting.map(\.declaration.name.text))
            // Held types still waiting to be read; a loop of members is read anyway, and refused.
            var ready = waiting.filter { done.isSuperset(of: heldTypes($0.declaration).intersection(names)) }
            if ready.isEmpty { ready = waiting }
            for (file, declaration) in ready {
                var reader = ModelReader(file: file, shared: shared, sharedStructs: plain)
                reader.declarationFiles = files
                reader.values = values
                reader.members = members
                reader.targets = targets
                let issues = authoringDiagnostics(in: declaration)
                for issue in issues {
                    let refusal = ExprReader(file: file).refuse(issue.node, issue.message)
                    diagnostics.append(Diagnostic(refusal, locations[file]!))
                }
                if issues.isEmpty, let result = reader.read(declaration) {
                    read[declaration.id] = result.model
                    members[declaration.name.text] = result.member
                    targets[declaration.name.text] = result.model
                }
                done.insert(declaration.name.text)
                diagnostics += reader.refusals.map { Diagnostic($0, locations[$0.span.file]!) }
            }
            let finished = Set(ready.map(\.declaration.id))
            waiting.removeAll { finished.contains($0.declaration.id) }
        }
        let models = order.compactMap { read[$0] }
        return Result(models: models, diagnostics: diagnostics)
    }
}

/// A refusal shown to the author.
public struct Diagnostic: Sendable, Equatable, CustomStringConvertible {
    public let message: String
    public let span: SourceSpan
    public let line: Int
    public let column: Int

    init(_ refusal: Refusal, _ locations: SourceLocationConverter) {
        message = refusal.message
        span = refusal.span
        let location = locations.location(for: AbsolutePosition(utf8Offset: refusal.span.utf8.lowerBound))
        line = location.line
        column = location.column
    }

    public var description: String { "\(span.file):\(line):\(column): error: \(message)" }
}

/// Why a piece of Swift is outside the subset, and where it is.
struct Refusal: Error {
    let message: String
    let span: SourceSpan
}

extension Gate {
    /// The type names of a model's `@Owned` and `@Linked` members, as their starting values name
    /// them, and of the models its refinements return.
    private static func heldTypes(_ declaration: StructDeclSyntax) -> Set<String> {
        var result: Set<String> = []
        for member in declaration.memberBlock.members {
            if let variable = member.decl.as(VariableDeclSyntax.self), variable.attributes.has(Vocabulary.refinement),
                let type = variable.bindings.first?.typeAnnotation?.type.as(IdentifierTypeSyntax.self)?.name.text {
                result.insert(type)
                continue
            }
            guard let variable = member.decl.as(VariableDeclSyntax.self),
                variable.attributes.has(Vocabulary.owned) || variable.attributes.has(Vocabulary.linked),
                let made = variable.bindings.first?.initializer?.value.as(FunctionCallExprSyntax.self),
                let type = made.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text else { continue }
            result.insert(type)
        }
        return result
    }
}
