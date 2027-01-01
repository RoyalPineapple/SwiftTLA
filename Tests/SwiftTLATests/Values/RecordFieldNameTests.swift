import Testing

/// Record field names reach TLA+ as bare fields when they are legal TLA+ identifiers and as
/// string keys otherwise, through construction, access, update and enumeration alike.
struct RecordFieldNameTests {
    @Test("Record construction and access retain keys across execution and TLA rendering", arguments: [
        ("z", true), ("IF", true), ("WF_", true), ("_", true),
        ("WF_z", false), ("SF_z", false), ("_1", false)
    ])
    func recordFieldNames(field: String, bareField: Bool) throws {
        let swift = field == "_" ? "`_`" : field
        let turn = try CheckedTurn(source: """
            @TLAModel struct RecordIdentity {
                struct Pair: Hashable { var \(swift): Int; var a: Int }
                private(set) var count = 0
                private(set) var __RecordIdentity_record0 = 2
                private(set) var raw = Pair(\(swift): 0, a: 2)
                @Action mutating func update() { raw.\(swift) = count }
                @Invariant var Equal: Bool { Pair(\(swift): count, a: __RecordIdentity_record0) == raw }
                @Invariant var Read: Bool { raw.\(swift) == 0 }
                @Invariant var Domain: Bool {
                    Set((0...1).flatMap { first in
                        (0...1).map { second in Pair(\(swift): second, a: first) }
                    }).count == 4
                }
                @Invariant var StrictRead: Bool { Pair(\(swift): count, a: 1 / 0).\(swift) == 0 }
            }
            """, declaration: "RecordIdentity")
        let equal = try turn.definition("Equal")
        let formalDomain = try turn.definition("Domain")
        let strict = try turn.definition("StrictRead")
        #expect(strict.components(separatedBy: "SwiftDiv(1, 0)").count == 2)
        #expect(try turn.definition("StrictRead_defined") == "0 /= 0")
        #expect(equal.components(separatedBy: "__RecordIdentity_record0").count == 2)
        if bareField {
            #expect(equal == "[\(field) |-> count, a |-> __RecordIdentity_record0] = raw")
            #expect(try turn.definition("Read") == "raw.\(field) = 0")
            #expect(try turn.definition("update").contains("[raw EXCEPT !.\(field) = count]"))
        } else {
            #expect(equal == "\"\(field)\" :> count @@ \"a\" :> __RecordIdentity_record0 = raw")
            #expect(try turn.definition("Read") == "raw[\"\(field)\"] = 0")
            #expect(try turn.definition("update").contains("[raw EXCEPT ![\"\(field)\"] = count]"))
            #expect(!turn.bundle.tla.contains("\(field) |-> "))
            #expect(!turn.bundle.tla.contains(".\(field)"))
        }
        if field == "z" {
            #expect(formalDomain.contains("Cardinality([z: 0..1, a: 0..1]) = 4"))
        } else {
            #expect(!formalDomain.contains("\(field): "))
            #expect(formalDomain.contains("Cardinality(UNION "))
            #expect(formalDomain.contains(#"second \in 0..1"#))
            #expect(formalDomain.contains(#"first \in 0..1"#))
            #expect(try turn.definition("TypeOK").contains("DOMAIN raw = {\"\(field)\", \"a\"}"))
        }
    }

    @Test("A record with no fields is refused at its declaration, since TLA+ has no empty record")
    func emptyRecordIsRefused() {
        let refusals = gateRefusals(source: """
            @TLAModel struct EmptyRecord {
                struct Nothing: Hashable {}
                private(set) var raw = Nothing()
                @Action mutating func reset() { raw = Nothing() }
            }
            """)
        #expect(refusals.first == "A struct of values has at least one stored property.")
    }
}
