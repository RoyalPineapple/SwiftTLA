import Foundation
import Testing
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

@Suite("Checked view kind mismatch")
struct CheckedViewKindMismatchTests {
    @Test("Only total field checks on a stable record can use record-set membership")
    func recordMembershipPreservesReachedFailures() throws {
        let shape = FormalValueShape.record([.init(name: "tag", shape: .finite(typeName: "Tag", values: [.int(1)])),
            .init(name: "balance", shape: .integer)])
        func predicate(_ balance: CompiledValueType, group: Bool) throws -> String {
            let source = CompiledValueType.record([.init(name: "tag", type: .int), .init(name: "balance", type: balance)])
            return try shape.predicate(for: "r", sourceType: source, recordInput: group ? source : nil)
        }
        #expect(try predicate(.int, group: true).contains(#"r \in [tag: {1}, balance: Int]"#))
        let fields = CompiledValueType.record([.init(name: "tag", type: .int), .init(name: "balance", type: .int)])
        let distinctKeys = CompiledValueType.oneOf(.record([.init(name: "other", type: .unknown)]), fields)
        #expect(try shape.predicate(for: "r", sourceType: distinctKeys, recordInput: distinctKeys)
            .contains(#"r \in [tag: {1}, balance: Int]"#))
        let uncertain = CompiledValueType.oneOf(.dictionary(.string, .unknown), fields)
        #expect(try shape.predicate(for: "r", sourceType: uncertain, recordInput: uncertain)
            == shape.predicate(for: "r", sourceType: uncertain))
        // A rejected tag must still short-circuit a potentially invalid integer membership.
        #expect(try predicate(.unknown, group: true) == predicate(.unknown, group: false))
        #expect(try !predicate(.int, group: false).contains("balance: Int"))
    }

    @Test("A checked record may carry variants distinguished by their field names")
    func checkedRecordVariants() {
        let debit = FormalValueShape.record([.init(name: "amount", shape: .integer)])
        let credit = FormalValueShape.record([.init(name: "account", shape: .string)])
        let payload = FormalValueShape.union(debit, credit)
        let envelope = FormalValueShape.record([.init(name: "block", shape: payload)])
        #expect(envelope.isSupported)
        #expect(envelope.accepts(CompiledValue(formal: .record(["block": .record(["amount": .int(1)])]))))
        #expect(envelope.accepts(CompiledValue(formal: .record(["block": .record(["account": .string("a")])]))))
        #expect(!envelope.accepts(CompiledValue(formal: .record(["block": .record(["previous": .int(1)])]))))
        #expect(!FormalValueShape.union(debit, .sequence(.integer)).isSupported)
    }

    @Test("Nested collection views reject disjoint member kinds without partial predicates")
    func nestedCollectionViewsRemainTotal() throws {
        let set = try FormalValueShape.set(.sequence(.integer))
            .predicate(for: "members", sourceType: .set(.int))
        #expect(set.contains(": FALSE"))
        #expect(!set.contains("DOMAIN _shapeMember0"))

        let function = try FormalValueShape.function(key: .integer, value: .sequence(.integer))
            .predicate(for: "mapping", sourceType: .dictionary(.int, .int))
        #expect(function.contains("/\\ (FALSE)"))
        #expect(!function.contains("DOMAIN mapping[_shapeMember0]"))

        let tuple = try FormalValueShape.tuple([.sequence(.integer)])
            .predicate(for: "pair", sourceType: .tuple([.int]))
        #expect(tuple.contains("/\\ (FALSE)"))
        #expect(!tuple.contains("DOMAIN pair[1]"))

        let wrongLength = try FormalValueShape.tuple([.integer, .integer])
            .predicate(for: "pair", sourceType: .tuple([.int]))
        #expect(wrongLength == "FALSE")

        #expect(throws: CompilationDiagnostic.self) {
            try FormalValueShape.record([]).predicate(for: "unknown", sourceType: .named("Missing"))
        }
    }
}
