import Crypto
import Foundation

/// A linked child supplies its behavior at installation. Only code the owner
/// executes itself belongs here, including its owned members and their helpers.
enum ReductionIdentity {
    static func digest(_ model: Any.Type) -> String? {
        var path = Set<ObjectIdentifier>()
        return digest(model, path: &path)
    }

    private static func digest(_ model: Any.Type, path: inout Set<ObjectIdentifier>) -> String? {
        let key = ObjectIdentifier(model)
        guard let model = model as? any CheckableModel.Type, let source = model._swiftTLAGeneratedSwift,
              path.insert(key).inserted else { return nil }
        defer { path.remove(key) }
        let name = String(reflecting: model)
        // Local or anonymous contexts can contain process-specific addresses.
        guard !name.contains("(unknown context") else { return nil }
        var values = ["SwiftTLA.executable.v1", name, source.digest, String(Int.bitWidth), source.build]
        for child in source.owned {
            guard let dependency = digest(child, path: &path) else { return nil }
            values.append(dependency)
        }
        let bytes = values.map { "\($0.utf8.count):\($0)" }.joined().utf8
        return SHA256.hash(data: Data(bytes)).map { String(format: "%02x", $0) }.joined()
    }
}

extension TLAStateProjection {
    /// Use the field's own formal conversion. Never deserialize an executable
    /// representative or invent a default when a field cannot be decoded.
    @_documentation(visibility: internal)
    public func _restoringField<Value>(_ token: Token, matching _: Value) -> Value? {
        guard let value = value(for: token), let type = Value.self as? any TLAValueType.Type,
              let restored = type.init(formalValue: value) else { return nil }
        return restored as? Value
    }
}
