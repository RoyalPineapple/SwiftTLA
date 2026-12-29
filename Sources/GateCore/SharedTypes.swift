import SwiftSyntax
import SwiftTLACheckedModel

/// Resolve imported value declarations in their own module. A same-named
/// nested type in the importing model must never change a record's fields.
struct SharedTypes {
    private let module: String
    private let enums: [String: EnumReader.Declared]
    private let records: [String: ModelType.Record]

    init?(module: String, declarations: [DeclSyntax]) {
        var reader = ExprReader(file: module)
        guard reader.readTypes(declarations).isEmpty,
            reader.enums.count + reader.records.count == declarations.count,
            ClosedWorld.standardTypes.isDisjoint(with: reader.records.keys),
            ClosedWorld.standardTypes.isDisjoint(with: reader.enums.keys),
            Set(reader.enums.keys).isDisjoint(with: reader.records.keys) else { return nil }
        self.module = module
        enums = reader.enums
        records = reader.records
    }

    /// Imports from two modules cannot give an unqualified name a unique
    /// meaning. Leave it unavailable unless the model supplies its own type.
    @discardableResult
    static func install(_ imports: [SharedTypes], hiding local: Set<String>, in reader: inout ExprReader) -> [String: String] {
        var owners: [String: [String]] = [:]
        for types in imports {
            for name in Set(types.enums.keys).union(types.records.keys) where !local.contains(name) {
                owners[name, default: []].append(types.module)
            }
        }
        reader.ambiguousTypes = owners.filter { $0.value.count > 1 }
        let hidden = local.union(reader.ambiguousTypes.keys)
        for types in imports {
            for (name, value) in types.enums where !hidden.contains(name) { reader.enums[name] = value }
            for (name, value) in types.records where !hidden.contains(name) { reader.records[name] = value }
        }
        return owners.compactMapValues { $0.count == 1 ? $0.first : nil }
    }
}

extension ExprReader {
    /// A record may contain an enum and an enum may carry a record declared later.
    mutating func readTypes(_ declarations: [DeclSyntax], recording own: Set<SyntaxIdentifier>? = nil) -> [SyntaxIdentifier: Refusal] {
        let record = recordType
        defer { recordType = record }
        var waiting = declarations
        var problems: [SyntaxIdentifier: Refusal] = [:]
        while !waiting.isEmpty {
            let count = waiting.count
            problems.removeAll()
            waiting = waiting.filter { node in
                // Other file-level declarations are indexed here even if this model never names them.
                recordType = own?.contains(node.id) == false ? nil : record
                do throws(Refusal) {
                    if let item = node.as(EnumDeclSyntax.self) {
                        enums[item.name.text] = try EnumReader(expressions: self).read(item)
                    } else if let item = node.as(StructDeclSyntax.self) {
                        records[item.name.text] = try RecordReader(expressions: self).read(item)
                    } else if let alias = node.as(TypeAliasDeclSyntax.self) {
                        guard alias.genericParameterClause == nil else {
                            throw refuse(alias.name, "A generic `typealias` is not in the subset.")
                        }
                        aliases[Name.unescaped(alias.name.text)] = try TypeReader(expressions: self).read(alias.initializer.value)
                    }
                    return false
                } catch {
                    problems[node.id] = error
                    return true
                }
            }
            if waiting.count == count { break }
        }
        return problems
    }
}
