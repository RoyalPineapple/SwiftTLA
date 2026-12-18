import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport
import SwiftTLAMacros
import Testing
@testable import SwiftTLADeclarationExpansion
@testable import SwiftTLACompiler

/// Generated identities compare and hash each field through its type's typed formal identity
/// and never build a formal value.
@Suite("Generated identities compare fields through typed formal identity")
struct GeneratedFormalIdentitySourceTests {
    private static func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// The names word is the seedless word of the field names in formal name order, computed
    /// independently (FNV-1a 64 then the MurmurHash3 finalizer, in Python).
    @Test("a record compares fields in declaration order and hashes its names word, then fields in formal name order")
    func recordIdentity() throws {
        let members = nativeRecordValueMembers(fields: ["zeta", "alpha"], access: "package ")
        let identity = try #require(members.components(separatedBy: "static func _formalRecordFieldName").first)
        #expect(Self.normalized(identity) == Self.normalized("""
            package static func _formallyEqual(_ lhs: Self, _ rhs: Self) -> SwiftTLA.TLAValue.BooleanLiteralType {
                SwiftTLA._formalValuesEqual(lhs.`zeta`, rhs.`zeta`) && SwiftTLA._formalValuesEqual(lhs.`alpha`, rhs.`alpha`)
            }
            package static func _formalHash(_ value: Self, into hasher: inout SwiftTLA._NativeMachineOperations.StateHasher) {
                SwiftTLA._FormalHash.record(namesWord: 0xd11cd6c797eb4ac2, into: &hasher)
                SwiftTLA._combineFormalHash(value.`alpha`, into: &hasher)
                SwiftTLA._combineFormalHash(value.`zeta`, into: &hasher)
            }
            package static func equal(_ lhs: Self, _ rhs: Self) -> SwiftTLA.TLAValue.BooleanLiteralType { _formallyEqual(lhs, rhs) }
            package static func hash(_ value: Self, into hasher: inout SwiftTLA._NativeMachineOperations.StateHasher) { _formalHash(value, into: &hasher) }
            package static var _formalKind: SwiftTLA._FormalKind { .record(namesWord: 0xd11cd6c797eb4ac2) }
            package
            """))
        #expect(!identity.contains("tlaValue"))
    }

    @Test("a record initializer matches exact field spellings in formal order")
    func recordInitializerNames() {
        let members = nativeRecordValueMembers(fields: ["é", "zeta"], access: "")
        #expect(members.contains(#"record.fields[0].name.utf8.elementsEqual("zeta".utf8)"#))
        #expect(members.contains(#"record.fields[1].name.utf8.elementsEqual("é".utf8)"#))
    }

    @Test("a record without fields is one formal value")
    func emptyRecordIdentity() throws {
        let members = nativeRecordValueMembers(fields: [], access: "")
        let identity = try #require(members.components(separatedBy: "static func _formalRecordFieldName").first)
        #expect(identity.contains("-> SwiftTLA.TLAValue.BooleanLiteralType {\n    true\n}"))
        #expect(identity.contains("SwiftTLA._FormalHash.record(namesWord: 0x7bd3144f29c0cc9e, into: &hasher)\n}"))
        #expect(!identity.contains("tlaValue"))
    }

    @Test("a finite enum states the kind its declared encoding gives every case, and nothing otherwise")
    func finiteEnumKind() throws {
        func kind(_ source: String) throws -> String? {
            let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(EnumDeclSyntax.self))
            return finiteEnumFormalKind(declaration)
        }
        #expect(try kind("enum A: String, CaseIterable, FiniteTLAValueDomain { case a, b\nvar tlaValue: TLAValue { .constant(rawValue) } }") == ".constant")
        #expect(try kind("enum A: String, CaseIterable, FiniteTLAValueDomain { case a = \"x\"\nvar tlaValue: TLAValue { .string(rawValue) } }") == ".string")
        #expect(try kind("enum A: Int, CaseIterable, FiniteTLAValueDomain { case a, b\nvar tlaValue: TLAValue { .int(rawValue) } }") == ".integer")
        // Cases encoded to two different cases of `TLAValue`.
        #expect(try kind("""
            enum A: String, CaseIterable, FiniteTLAValueDomain { case a, b
            var tlaValue: TLAValue { switch self { case .a: .string(rawValue)\ncase .b: .constant(rawValue) } } }
            """) == nil)
        // An encoding the compiler does not read, and no encoding in the body.
        #expect(try kind("enum A: Int, CaseIterable, FiniteTLAValueDomain { case a\nvar tlaValue: TLAValue { .string(\"a\") } }") == nil)
        #expect(try kind("enum A: String, CaseIterable, FiniteTLAValueDomain { case a, b }") == nil)
    }

    @Test("authored state compares fields holding source types formally and other fields with Swift equality")
    func stateIdentity() {
        let members = IdentityMembers.record(fields: ["count", "slot"], formalFields: ["slot"])
        let source = members.map(\.trimmedDescription)
        #expect(source == [
            "public static func == (lhs: Self, rhs: Self) -> SwiftTLA.TLAValue.BooleanLiteralType {\n"
                + "guard lhs.`count` == rhs.`count` else { return false }\n"
                + "guard SwiftTLA._formalValuesEqual(lhs.`slot`, rhs.`slot`) else { return false }\n"
                + "return true\n}",
            "public func hash(into hasher: inout SwiftTLA._NativeMachineOperations.StateHasher) {\n"
                + "hasher.combine(self.`count`)\nSwiftTLA._combineFormalHash(self.`slot`, into: &hasher)\n}",
        ])
    }

    @Test("generated state compares enum aliases by formal identity")
    func publicStateCoalescesFormalEnumAliases() {
        let on = FormalAliasStateModel.State(status: .on)
        let alias = FormalAliasStateModel.State(status: .alias)
        let off = FormalAliasStateModel.State(status: .off)
        #expect(on.status != alias.status)
        #expect(on == alias)
        #expect(on != off)
        #expect(Set([on, alias, off]).count == 2)
    }

    @Test("action payloads holding source types compare formally")
    func actionIdentity() throws {
        let declaration = try #require(Parser.parse(source: "enum Action { case pick(Int, Slot)\ncase stop }")
            .statements.first?.item.as(EnumDeclSyntax.self))
        let source = IdentityMembers.actions(declaration, formalPayloads: ["pick": [1]])
            .map(\.trimmedDescription).joined(separator: "\n")
        #expect(source.contains("case (.`pick`(let _lhs0, let _lhs1), .`pick`(let _rhs0, let _rhs1)): "
            + "return _lhs0 == _rhs0 && SwiftTLA._formalValuesEqual(_lhs1, _rhs1)"))
        #expect(source.contains("hasher.combine(_value0)\nSwiftTLA._combineFormalHash(_value1, into: &hasher)"))
        #expect(!source.contains("tlaValue"))
    }
}

@TLAModel
public struct FormalAliasStateModel {
    public enum Status: String, CaseIterable, FiniteTLAValueDomain, StateExprConvertible {
        case on = "e\u{301}", off, alias = "é"

        public static var defaultValue: Self { .on }
        public static let finiteValues: [Self] = [.on, .off]
    }

    private(set) public var status: Status = .on

    @Action("turnOff") mutating func turnOff() { status = .off }
}
