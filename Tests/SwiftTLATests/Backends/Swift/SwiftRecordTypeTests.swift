import SwiftTLACompilerSupport
import Foundation
import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct SwiftRecordTypeTests {
    @Test("record union fields retain ordered Swift alternatives without anonymous value types")
    func preservesDeclaredUnionFields() throws {
        let resolver = SourceTypeResolver(metadata: try swiftRecordMetadata("""
            struct Packet: Hashable, Sendable { let payload: OneOf<Int, Bool> }
            """))
        let union = CompiledValueType.oneOf(.int, .bool)
        #expect(try resolver.resolve("OneOf<Int, Bool>") == union)
        #expect(try resolver.resolve("Packet") == .nominalRecord("Model.Packet", [.init(name: "payload", type: union)]))
        #expect(union.components == [.int, .bool])
        #expect(union.swiftType == "OneOf<Int, Bool>")
        let declarations = NativeTypeDeclarations(types: [union], literals: [], namedDomains: [:])
        #expect(declarations.unions.isEmpty)
        #expect(declarations.finiteValues.isEmpty)
        #expect(throws: CompilationDiagnostic.self) { try resolver.resolve("OneOf<Int, Int>") }
        #expect(throws: CompilationDiagnostic.self) { try resolver.resolve("OneOf<OneOf<Int, Bool>, Int>") }
    }

    @Test("record unions preserve nominal alternatives and reject ambiguous field sets")
    func resolvesRecordAlternatives() throws {
        let resolver = SourceTypeResolver(metadata: try swiftRecordMetadata("""
            struct First { let a: Int; let z: Int }
            struct Second { let a: Int; let b: Int }
            struct Duplicate { let z: Int; let a: Int }
            struct Flagged { let a: Bool; let z: Int }
            """))
        let first = try resolver.resolve("First")
        let second = try resolver.resolve("Second")
        #expect(try resolver.resolve("OneOf<First, Second>") == .oneOf(first, second))
        #expect(try resolver.resolve("OneOf<First, Flagged>") == .oneOf(first, resolver.resolve("Flagged")))
        #expect(throws: CompilationDiagnostic.self) { try resolver.resolve("OneOf<First, Duplicate>") }
        #expect(throws: CompilationDiagnostic.self) { try resolver.resolve("OneOf<First, OneOf<Second, First>>") }
    }

    @Test("Swift records retain declaration identity, field order, and nested collection types")
    func resolvesNominalRecords() throws {
        let resolver = SourceTypeResolver(metadata: try swiftRecordMetadata("""
            struct Item: Hashable, Sendable { let value: Int }
            struct Packet: Hashable, Sendable {
                let sequence: Int
                let items: [Item]
                let recipients: Set<String>
                static let revision: Int = 1
            }
            typealias Message = Packet
            """))
        let item = CompiledValueType.nominalRecord("Model.Item", [.init(name: "value", type: .int)])
        let packet = CompiledValueType.nominalRecord("Model.Packet", [
            .init(name: "sequence", type: .int),
            .init(name: "items", type: .array(item)),
            .init(name: "recipients", type: .set(.string))
        ])
        #expect(try resolver.resolve("Packet") == packet)
        #expect(try resolver.resolve("Model.Packet") == packet)
        #expect(try resolver.resolve("Message") == packet)
        #expect(try resolver.resolve("[String: Message]") == .dictionary(.string, packet))
        #expect(packet.swiftType == "Model.Packet")
        #expect(packet.resolved)
        #expect(try resolver.formalShape(for: "Packet") == .record([
            .init(name: "sequence", shape: .integer),
            .init(name: "items", shape: .sequence(.record([.init(name: "value", shape: .integer)]))),
            .init(name: "recipients", shape: .set(.string))
        ]))
    }

    @Test("concrete generic records retain the resolved specialization and stored field shapes")
    func resolvesConcreteGenericRecords() throws {
        let metadata = try swiftRecordMetadata("""
            typealias Count = Int
            struct Packet<Key, Value> { let key: Key; let values: [Value] }
            """)
        let integer = CompiledValueType.nominalRecord("Model.Packet<Swift.Int, Swift.Bool>", [
            .init(name: "key", type: .int), .init(name: "values", type: .array(.bool))
        ])
        let boolean = CompiledValueType.nominalRecord("Model.Packet<Swift.Bool, Swift.Int>", [
            .init(name: "key", type: .bool), .init(name: "values", type: .array(.int))
        ])
        let cases = [("Packet<Int, Bool>", integer), ("Model.Packet<Bool, Int>", boolean)]
        for order in [cases, Array(cases.reversed())] {
            let resolver = SourceTypeResolver(metadata: metadata)
            for (source, expected) in order { #expect(try resolver.resolve(source) == expected) }
            #expect(try resolver.resolve("Packet<Count, Swift.Bool>") == integer)
            #expect(resolver.authoredRecords[integer]?.fields == ["key": .int, "values": .array(.bool)])
            #expect(resolver.authoredRecords[boolean]?.fields == ["key": .bool, "values": .array(.int)])
            #expect(throws: CompilationDiagnostic.self) { try resolver.resolve("Packet<Bool>") }
            #expect(throws: CompilationDiagnostic.self) { try resolver.resolve("Packet") }
        }
    }

    @Test("equally named record declarations in different models retain distinct identities")
    func retainsEnclosingDeclaration() throws {
        let declaration = "struct Packet { let value: Int }"
        let first = try SourceTypeResolver(metadata: swiftRecordMetadata(declaration, owner: "First")).resolve("Packet")
        let second = try SourceTypeResolver(metadata: swiftRecordMetadata(declaration, owner: "Second")).resolve("Packet")
        #expect(first != second)
        #expect(throws: CompilationDiagnostic.self) { try CompiledValueType.merge(first, second) }
    }

    @Test("identical record fields do not merge distinct Swift declarations or erase nominal identity")
    func rejectsStructuralSubstitution() throws {
        let resolver = SourceTypeResolver(metadata: try swiftRecordMetadata("""
            struct Request { let value: Int }
            struct Reply { let value: Int }
            """))
        let request = try resolver.resolve("Request")
        let reply = try resolver.resolve("Reply")
        let structural = CompiledValueType.record([.init(name: "value", type: .int)])
        let types = try CompiledTypeContext(enums: .init(), formalNames: [:])
        #expect(request != reply)
        #expect(try CompiledValueType.merge(request, request) == request)
        for other in [reply, structural] {
            #expect(throws: CompilationDiagnostic.self) { try CompiledValueType.merge(request, other) }
            #expect(!types.canProjectRead(request, to: other))
            #expect(!types.canProjectRead(other, to: request))
        }
    }

    @Test("record type inference preserves unresolved field paths")
    func preservesUnresolvedFields() throws {
        let pending = CompiledValueType.nominalRecord("Packet", [.init(name: "items", type: .array(.unknown))])
        let resolved = CompiledValueType.nominalRecord("Packet", [.init(name: "items", type: .array(.int))])
        #expect(!pending.resolved)
        #expect(pending.missingTypePaths() == ["value.items.element"])
        #expect(try CompiledValueType.merge(pending, resolved) == resolved)
        #expect(resolved.strictlyContains(.int))
    }

    @Test("Both spellings of an optional integer preserve the field and the missing value")
    func optionalRecordField() throws {
        for spelling in ["Optional<Int>", "Int?"] {
            let metadata = try swiftRecordMetadata("struct Record { let optional: \(spelling) }")
            let resolver = SourceTypeResolver(metadata: metadata)
            let value = CompiledValueType.oneOf(.finite([.constant("None")]), .int)
            #expect(try resolver.resolve("Record") == .nominalRecord("Model.Record", [
                .init(name: "optional", type: value)
            ]))
        }
    }

    @Test("unsupported Swift record declarations fail at the offending source", arguments: [
        ("struct Record { let value = 1 }", "value"),
        ("struct Record { var value: Int { 1 } }", "value"),
        ("struct Record { var children: [Record] }", "Record"),
        ("struct Record { let missing: [Missing] }", "Missing"),
        ("struct Record { let optional: Optional<String> }", "Optional"),
        ("struct Record { let members: Set<Int, Bool> }", "Set"),
        ("struct Record { let choice: OneOf<Int> }", "OneOf"),
        ("struct Record { let raw: TLAValue }", "TLAValue"),
        ("struct Record { let callback: (Int) -> Int }", "("),
        ("struct Record { let value: Int; init(value: Int) { self.value = value + 1 } }", "init"),
        ("struct Record { @Wrapper var value: Int }", "@"),
        ("struct Record<T> { let value: T }", "Record")
    ])
    func rejectsUnsupportedRecords(_ declaration: String, _ offendingToken: String) throws {
        let metadata = try swiftRecordMetadata(declaration)
        let record = try #require(metadata.structs["Record"])
        let token = try #require(Array(record.tokens(viewMode: .sourceAccurate)).last { $0.text == offendingToken })
        let resolver = SourceTypeResolver(metadata: metadata)
        do {
            _ = try resolver.resolve("Record")
            Issue.record("Unsupported record must fail during type resolution")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.sourceOffset == token.positionAfterSkippingLeadingTrivia.utf8Offset)
        }
    }

    @Test("synthetic type spellings do not invent source locations")
    func leavesSyntheticTypeErrorsUnlocated() {
        do {
            _ = try SourceTypeResolver().resolve("TLAValue")
            Issue.record("Raw TLAValue must not resolve as a Swift state type")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.sourceOffset == nil)
        } catch {
            Issue.record("Expected a compilation diagnostic: \(error)")
        }
    }
}
