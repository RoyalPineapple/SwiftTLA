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
        var models: [Model] = []
        for (file, tree) in trees {
            for item in tree.statements {
                guard let declaration = item.item.as(StructDeclSyntax.self), declaration.attributes.has(Vocabulary.model) else { continue }
                var reader = ModelReader(file: file, shared: shared, sharedStructs: plain)
                reader.declarationFiles = files
                reader.values = values
                if let model = reader.read(declaration) { models.append(model) }
                diagnostics += reader.refusals.map { Diagnostic($0, locations[$0.span.file]!) }
            }
        }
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
