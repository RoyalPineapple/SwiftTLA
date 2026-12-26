import UpstreamPorts
import PortRegistry
import PortTestScope
import Foundation
import SwiftTLA
import Testing
@testable import UpstreamParity

struct CanonicalBinaryStateTests {
    @Test("a view value has a distinct exact identity from a full state")
    func viewValueBytes() throws {
        let projection = try state([("View", .int(1))])
        let expected = Data("STLAVW01".utf8) + Data([
            0, 0, 0, 1,
            0, 0, 0, 4, 0x56, 0x69, 0x65, 0x77,
            1, 0, 0, 0, 8, 0, 0, 0, 0, 0, 0, 0, 1
        ])
        #expect(try CanonicalBinaryState.encode(projection, viewed: true) == expected)
        #expect(try CanonicalBinaryState.encode(projection) != expected)
        #expect(CanonicalBinaryState.isView(expected))
        try CanonicalBinaryState.validate(expected)
        #expect(throws: CanonicalBinaryState.CodingError.malformed) {
            try CanonicalBinaryState.encode(state([("x", .int(1))]), viewed: true)
        }
    }

    @Test("a tuple VIEW retains repeated and reordered full-state fields byte for byte")
    func encodesTupleViewFromFullState() throws {
        let a = TLAValue.function([.int(1): .set([.string("é")])])
        let b = TLAValue.tuple([.string("e\u{301}")])
        let full = try state([("z", b), ("a", a)])
        var representative = CanonicalBinaryState.Encoder()
        var key = CanonicalBinaryState.Encoder()
        try representative.encode(full, tupleView: [1, 0, 1], key: &key)
        #expect(try Data(key.bytes) == CanonicalBinaryState.encode(state([("View", .tuple([b, a, b]))]), viewed: true))
        #expect(try Data(representative.bytes) == CanonicalBinaryState.encode(full))
        #expect(throws: CanonicalBinaryState.CodingError.malformed) {
            try representative.encode(full, tupleView: [2], key: &key)
        }
    }

    @Test("a state value has a versioned, unambiguous byte identity")
    func exactStateBytes() throws {
        let projection = try state([("x", .int(1))])
        let expected = Data([
            0x53, 0x54, 0x4c, 0x41, 0x53, 0x56, 0x30, 0x31,
            0, 0, 0, 1,
            0, 0, 0, 1, 0x78,
            1, 0, 0, 0, 8, 0, 0, 0, 0, 0, 0, 0, 1
        ])
        #expect(try CanonicalBinaryState.encode(projection) == expected)
        try CanonicalBinaryState.validate(expected)
        #expect(try CanonicalBinaryState.encode(state([("x", .bool(true))])) != expected)

        var encoder = CanonicalBinaryState.Encoder()
        try encoder.encode(state([("x", .tuple([.string("a longer value"), .bool(true)]))]))
        try encoder.encode(projection)
        #expect(Data(encoder.bytes) == expected)

        let nested = Data([
            0x53, 0x54, 0x4c, 0x41, 0x53, 0x56, 0x30, 0x31,
            0, 0, 0, 1,
            0, 0, 0, 1, 0x78,
            6, 0, 0, 0, 16,
            0, 0, 0, 2,
            2, 0, 0, 0, 1, 1,
            3, 0, 0, 0, 1, 0x41
        ])
        #expect(try CanonicalBinaryState.encode(state([("x", .tuple([.bool(true), .string("A")]))])) == nested)
        try CanonicalBinaryState.validate(nested)
    }

    @Test("canonical state decoding rejects truncated and invalid UTF-8 values")
    func malformedStateBytes() throws {
        var valid = try CanonicalBinaryState.encode(state([("x", .string("value"))]))
        var truncated = valid
        truncated.removeLast()
        #expect(throws: CanonicalBinaryState.CodingError.self) {
            try CanonicalBinaryState.validate(truncated)
        }
        valid[16] = 0xff
        #expect(throws: CanonicalBinaryState.CodingError.self) {
            try CanonicalBinaryState.validate(valid)
        }
    }

    @Test("unordered values are stable while tuple order remains significant")
    func collectionIdentity() throws {
        let first = try state([
            ("z", .set([.string("b"), .string("a")])),
            ("a", .record(["right": .int(2), "left": .int(1)]))
        ])
        let reordered = try state([
            ("a", .record(["left": .int(1), "right": .int(2)])),
            ("z", .set([.string("a"), .string("b")]))
        ])
        #expect(try CanonicalBinaryState.encode(first) == CanonicalBinaryState.encode(reordered))
        #expect(try CanonicalBinaryState.encode(state([("x", .tuple([.int(1), .int(2)]))]))
            != CanonicalBinaryState.encode(state([("x", .tuple([.int(2), .int(1)]))])))
        let equivalentMembers = try state([("x", .set([
            .tuple([.int(1)]), .function([.int(1): .int(1)])
        ]))])
        let oneMember = try state([("x", .set([.tuple([.int(1)])]))])
        #expect(try CanonicalBinaryState.encode(equivalentMembers) == CanonicalBinaryState.encode(oneMember))
    }

    @Test("Unicode state names use byte order in both projection and evidence")
    func stateNameByteOrder() throws {
        let first = try state([("é", .int(1)), ("e\u{301}a", .int(2))])
        let reversed = try state([("e\u{301}a", .int(2)), ("é", .int(1))])
        #expect(first.entries.map(\.token.description) == ["e\u{301}a", "é"])
        let encoded = try CanonicalBinaryState.encode(first)
        #expect(encoded == (try CanonicalBinaryState.encode(reversed)))
        try CanonicalBinaryState.validate(encoded)
    }

    @Test("TLC-compatible function shapes share their full value identity")
    func functionIdentity() throws {
        let tuple = try state([("x", .tuple([.int(3), .int(4)]))])
        let function = try state([("x", .function([.int(2): .int(4), .int(1): .int(3)]))])
        #expect(try CanonicalBinaryState.encode(tuple) == CanonicalBinaryState.encode(function))

        let record = try state([("x", .record(["field": .bool(true)]))])
        let keyed = try state([("x", .function([.string("field"): .bool(true)]))])
        #expect(try CanonicalBinaryState.encode(record) == CanonicalBinaryState.encode(keyed))

        let modelKeyed = try state([("x", .function([.constant("p1"): .bool(true)]))])
        let expectedModelKeyed = Data([
            0x53, 0x54, 0x4c, 0x41, 0x53, 0x56, 0x30, 0x31,
            0, 0, 0, 1, 0, 0, 0, 1, 0x78,
            8, 0, 0, 0, 17, 0, 0, 0, 1,
            4, 0, 0, 0, 2, 0x70, 0x31,
            2, 0, 0, 0, 1, 1
        ])
        #expect(try CanonicalBinaryState.encode(modelKeyed) == expectedModelKeyed)

        let first = try state([("x", .function([
            .constant("p2"): .bool(false), .constant("p1"): .bool(true)
        ]))])
        let reordered = try state([("x", .function([
            .constant("p1"): .bool(true), .constant("p2"): .bool(false)
        ]))])
        let changed = try state([("x", .function([
            .constant("p1"): .bool(true), .constant("p2"): .bool(true)
        ]))])
        let encoded = try CanonicalBinaryState.encode(first)
        #expect(encoded == (try CanonicalBinaryState.encode(reordered)))
        #expect(encoded != (try CanonicalBinaryState.encode(changed)))
        try CanonicalBinaryState.validate(encoded)
    }

    @Test("generated field traversal supplies the same complete state and record VIEW to both consumers")
    func generatedProjectionConsumers() throws {
        let scenario = try NanoBlockchainChecks.small.request
        let machine = try #require(try scenario.initialOutcomes().states.first)
        let projection = try machine.formalProjection(of: machine.snapshot)
        let identity = try scenario.formalIdentityProjection(of: machine.snapshot, using: machine, atLevel: 0)
        let fields = try ["distributedLedger", "received"].map { name in
            let field = try #require(TLAStateProjection.Token(validating: name))
            return try #require(projection.value(for: field))
        }
        let viewField = try #require(TLAStateProjection.Token(validating: "View"))
        #expect(identity.value(for: viewField) == .record(["ledgers": fields[0], "received": fields[1]]))
        var materialized = false
        var walked = false
        var full = CanonicalBinaryState.Encoder(), key = CanonicalBinaryState.Encoder()
        try full.encode(tupleView: [3, 0, 3], key: &key, visit: {
            walked = try machine._visitFormalProjection(of: machine.snapshot, into: &$0)
            return walked
        }, projection: {
            materialized = true
            return projection
        })
        var reference = CanonicalBinaryState.Encoder(), view = CanonicalBinaryState.Encoder()
        try reference.encode(projection, tupleView: [3, 0, 3], key: &view)
        #expect(walked && !materialized)
        #expect(key.bytes == view.bytes)
        #expect(full.bytes == reference.bytes)
        var complete = CanonicalBinaryState.Encoder()
        try complete.encode(visit: { try machine._visitFormalProjection(of: machine.snapshot, into: &$0) },
            projection: {
                materialized = true
                return projection
            })
        #expect(!materialized)
        #expect(complete.bytes == reference.bytes)
    }

    @Test("tuple capture reports the same nested paths and first conversion failure as formal projection")
    func projectionFailureOrder() throws {
        let field = try #require(TLAStateProjection.Token(validating: "ledger"))
        func visit<S: _NativeProjectionSink>(_ sink: inout S, duplicate: String?) throws -> Bool {
            try sink.field(field, "1-invalid") { name, out in
                try out.record(_NativeProjectionRecord(["account"])) { _, child in try child.projected(.constant(name)) }
            }
            if duplicate == "set" {
                try sink.field(field, [1, 1]) { values, out in
                    try out.members(values) { item, child in try child.projected(.int(item)) }
                }
            } else if duplicate == "function" {
                let entries = [(key: 0, value: 1), (key: 0, value: 2)]
                try sink.field(field, entries) { pairs, out in
                    try out.function(pairs, key: { _, child in try child.literal(_NativeFormalLiteral(.constant("same"))) },
                        value: { value, child in try child.integer(value) })
                }
            }
            return true
        }
        for (duplicate, diagnostic) in [
            (nil as String?, TLAStateProjectionDiagnostic.invalidConstant(path: "ledger.account")),
            ("set", .invalidValue(path: "duplicate formal set element")),
            ("function", .invalidValue(path: "duplicate formal function key"))
        ] {
            func projection() throws -> TLAStateProjection {
                var values = _NativeProjectionCollector()
                _ = try visit(&values, duplicate: duplicate)
                return try values.projection()
            }
            var full = CanonicalBinaryState.Encoder(), key = CanonicalBinaryState.Encoder()
            #expect(throws: diagnostic) { try projection() }
            #expect(throws: diagnostic) {
                try full.encode(tupleView: [0], key: &key, visit: { try visit(&$0, duplicate: duplicate) },
                    projection: projection)
            }
            #expect(throws: diagnostic) {
                try full.encode(visit: { try visit(&$0, duplicate: duplicate) }, projection: projection)
            }
        }
    }

    @Test("distinct formal members with identical wire bytes retain the canonical set identity")
    func equivalentMemberCapture() throws {
        let token = try #require(TLAStateProjection.Token(validating: "members"))
        func visit<S: _NativeProjectionSink>(_ sink: inout S) throws -> Bool {
            try sink.field(token, [TLAValue.tuple([.int(1)]), .function([.int(1): .int(1)])]) { values, out in
                try out.members(values) { member, child in try child.projected(member) }
            }
            return true
        }
        var values = _NativeProjectionCollector()
        _ = try visit(&values)
        let projection = try values.projection()
        var full = CanonicalBinaryState.Encoder(), key = CanonicalBinaryState.Encoder()
        try full.encode(tupleView: [0, 0], key: &key, visit: visit, projection: { projection })
        var reference = CanonicalBinaryState.Encoder(), view = CanonicalBinaryState.Encoder()
        try reference.encode(projection, tupleView: [0, 0], key: &view)
        #expect(key.bytes == view.bytes)
        #expect(full.bytes == reference.bytes)
        var complete = CanonicalBinaryState.Encoder()
        try complete.encode(visit: visit, projection: { projection })
        #expect(try Data(complete.bytes) == CanonicalBinaryState.encode(projection))
    }

    @Test("typed leaves and functions write the bytes of their formal values", arguments: [false, true])
    func typedLeafEncoding(reversed: Bool) throws {
        let atom = _NativeFormalLiteral(.constant("h1"))
        let kind = _NativeFormalLiteral(.string("send"))
        let expected: [(String, TLAValue)] = [
            ("count", .int(-3)), ("flag", .bool(true)), ("label", .string("é")), ("atom", .constant("h1")),
            ("pair", .tuple([.int(1), .string("send")])), ("history", .tuple([.int(2), .int(1)])),
            ("empty", .tuple([])),
            ("sequence", .function([.int(2): .bool(false), .int(1): .bool(true)])),
            ("single", .function([.int(1): .bool(true)])),
            ("sparse", .function([.int(1): .bool(true), .int(3): .bool(false)])),
            ("negative", .function([.int(-1): .bool(true)])),
            ("noIntegers", .function([:])),
            ("named", .function([.string("b"): .int(2), .string("a"): .int(1)])),
            ("noNames", .function([:])),
            ("mapping", .function([.constant("h2"): .int(2), .constant("h1"): .int(1)])),
            ("noMapping", .function([:]))
        ]
        let integers: [String: [Int: Bool]] = [
            "sequence": [2: false, 1: true], "single": [1: true], "sparse": [1: true, 3: false],
            "negative": [-1: true], "noIntegers": [:]
        ]
        let names: [String: [String: Int]] = ["named": ["b": 2, "a": 1], "noNames": [:]]
        let mappings: [String: [String: Int]] = ["mapping": ["h2": 2, "h1": 1], "noMapping": [:]]
        func visit<S: _NativeProjectionSink>(_ sink: inout S) throws -> Bool {
            let order = reversed ? Array(expected.indices.reversed()) : Array(expected.indices)
            for index in order {
                let name = expected[index].0
                let token = try #require(TLAStateProjection.Token(validating: name))
                switch name {
                case "count": try sink.field(token, -3) { value, out in try out.integer(value) }
                case "flag": try sink.field(token, true) { value, out in try out.boolean(value) }
                case "label": try sink.field(token, "é") { value, out in try out.string(value) }
                case "atom": try sink.field(token, atom) { value, out in try out.literal(value) }
                case "pair":
                    try sink.field(token, 1) { value, out in
                        try out.tuple(2) { position, child in
                            if position == 0 { try child.integer(value) } else { try child.literal(kind) }
                        }
                    }
                case "history", "empty":
                    try sink.field(token, name == "empty" ? [] : [2, 1]) { values, out in
                        try out.sequence(values) { value, child in try child.integer(value) }
                    }
                case _ where integers[name] != nil:
                    try sink.field(token, integers[name]!) { entries, out in
                        try out.integerFunction(entries) { value, child in try child.boolean(value) }
                    }
                case _ where names[name] != nil:
                    try sink.field(token, names[name]!) { entries, out in
                        try out.stringFunction(entries, key: { $0 }) { value, child in try child.integer(value) }
                    }
                default:
                    try sink.field(token, mappings[name]!) { entries, out in
                        try out.function(entries, key: { key, child in try child.literal(_NativeFormalLiteral(.constant(key))) },
                            value: { value, child in try child.integer(value) })
                    }
                }
            }
            return true
        }
        let witness = try state(expected)
        var collected = _NativeProjectionCollector()
        _ = try visit(&collected)
        #expect(try collected.projection() == witness)
        var typed = CanonicalBinaryState.Encoder()
        var materialized = false
        try typed.encode(visit: visit, projection: {
            materialized = true
            return witness
        })
        #expect(!materialized)
        #expect(try Data(typed.bytes) == CanonicalBinaryState.encode(witness))
    }

    @Test("an evaluated VIEW writes the bytes of its formal value, and falls back for an invalid literal")
    func typedViewEncoding() throws {
        let view = try #require(TLAStateProjection.Token(validating: "View"))
        var key = CanonicalBinaryState.Encoder()
        var materialized = false
        try key.encode(view: EvaluatedIntegerView(value: 5), projection: {
            materialized = true
            return try TLAStateProjection(validating: [.init(token: view, value: .int(5))])
        })
        #expect(!materialized)
        let witness = try TLAStateProjection(validating: [.init(token: view, value: .int(5))])
        #expect(try Data(key.bytes) == CanonicalBinaryState.encode(witness, viewed: true))
        struct InvalidLiteral: _NativeFormalValue {
            func _visitFormalValue<Sink: _NativeProjectionSink>(into sink: inout Sink) throws {
                try sink.literal(_NativeFormalLiteral(.constant("1-invalid")))
            }
        }
        #expect(throws: TLAStateProjectionDiagnostic.invalidConstant(path: "View")) {
            try key.encode(view: InvalidLiteral(), projection: {
                try TLAStateProjection(validating: [.init(token: view, value: .constant("1-invalid"))])
            })
        }
    }

    @Test(arguments: ["spanning", "ap-spanning"])
    func messageDirectionSurvivesComparison(caseID: String) throws {
        let layout = try #require(publishedPorts().referenceTuples[caseID])
        let source = try state([("msg", .set([.tuple([.int(1), .int(2)])]))])
        let forward = try state([("msg", .set([.record(["sender": .int(1), "receiver": .int(2)])]))])
        let reverse = try state([("msg", .set([.record(["sender": .int(2), "receiver": .int(1)])]))])
        let mapped = try CanonicalBinaryState.mappingUpstreamTuples(CanonicalBinaryState.encode(source), layouts: layout)
        #expect(try mapped == CanonicalBinaryState.encode(forward))
        #expect(try mapped != CanonicalBinaryState.encode(reverse))
    }

    @Test func tupleKeysOfAFunctionBecomeRecords() throws {
        let layout = try #require(publishedPorts().referenceTuples["game-of-life-0"])
        let source = try state([("grid", .function([.tuple([.int(1), .int(2)]): .bool(true),
                                                    .tuple([.int(2), .int(1)]): .bool(false)]))])
        let ported = try state([("grid", .function([.record(["column": .int(1), "row": .int(2)]): .bool(true),
                                                    .record(["column": .int(2), "row": .int(1)]): .bool(false)]))])
        let transposed = try state([("grid", .function([.record(["column": .int(2), "row": .int(1)]): .bool(true),
                                                        .record(["column": .int(1), "row": .int(2)]): .bool(false)]))])
        let mapped = try CanonicalBinaryState.mappingUpstreamTuples(CanonicalBinaryState.encode(source), layouts: layout)
        #expect(try mapped == CanonicalBinaryState.encode(ported))
        #expect(try mapped != CanonicalBinaryState.encode(transposed))
    }

    @Test(arguments: ["paxos-mcvoting", "turing-paxos-voting", "byzpaxos-voteproof"])
    func eachAcceptorsVoteTuplesBecomeRecords(caseID: String) throws {
        let layout = try #require(publishedPorts().referenceTuples[caseID])
        func vote(_ ballot: Int, _ value: String) -> TLAValue {
            .record(["ballot": .int(ballot), "value": .constant(value)])
        }
        let source = try state([("votes", .function([
            .constant("a1"): .set([.tuple([.int(0), .constant("v1")]), .tuple([.int(1), .constant("v2")])]),
            .constant("a2"): .set([])]))])
        let ported = try state([("votes", .function([.constant("a1"): .set([vote(0, "v1"), vote(1, "v2")]),
                                                     .constant("a2"): .set([])]))])
        let mapped = try CanonicalBinaryState.mappingUpstreamTuples(CanonicalBinaryState.encode(source), layouts: layout)
        #expect(try mapped == CanonicalBinaryState.encode(ported))
        // The key stays with its own votes: moving them to another acceptor or pairing other ballots differs.
        let moved = try state([("votes", .function([.constant("a1"): .set([]),
                                                    .constant("a2"): .set([vote(0, "v1"), vote(1, "v2")])]))])
        let paired = try state([("votes", .function([.constant("a1"): .set([vote(0, "v2"), vote(1, "v1")]),
                                                     .constant("a2"): .set([])]))])
        #expect(try mapped != CanonicalBinaryState.encode(moved))
        #expect(try mapped != CanonicalBinaryState.encode(paired))
        let tuples = try state([("votes", .function([.constant("a1"): .set([.tuple([.int(0), .constant("v1")])]),
                                                     .constant("a2"): .set([.tuple([.int(1), .constant("v2")])])]))])
        let swapped = try state([("votes", .function([.constant("a1"): .set([.tuple([.int(1), .constant("v2")])]),
                                                      .constant("a2"): .set([.tuple([.int(0), .constant("v1")])])]))])
        #expect(try CanonicalBinaryState.mappingUpstreamTuples(CanonicalBinaryState.encode(tuples), layouts: layout)
            != CanonicalBinaryState.mappingUpstreamTuples(CanonicalBinaryState.encode(swapped), layouts: layout))
        // A set of votes without acceptors, a vote of three positions, or a bare value is not this shape.
        for unexpected: TLAValue in [.set([.tuple([.int(0), .constant("v1")])]),
                                     .function([.constant("a1"): .set([.tuple([.int(0), .constant("v1"), .int(2)])])]),
                                     .function([.constant("a1"): .tuple([.int(0), .constant("v1")])])] {
            #expect(throws: CanonicalBinaryState.CodingError.malformed) {
                try CanonicalBinaryState.mappingUpstreamTuples(CanonicalBinaryState.encode(state([("votes", unexpected)])),
                                                               layouts: layout)
            }
        }
    }

    @Test(arguments: ["dijkstra-mutex-0", "dijkstra-mutex-1"])
    func dijkstraTemporaryBecomesThePortsCases(caseID: String) throws {
        typealias Temporary = DijkstraMutexModel.Temporary
        let variants = try #require(publishedPorts().referenceVariants[caseID])
        let (p1, p2, p3) = (TLAValue.constant("p1"), TLAValue.constant("p2"), TLAValue.constant("p3"))
        func temp(_ values: [TLAValue: TLAValue]) throws -> Data {
            try CanonicalBinaryState.encode(state([("temp", .function(values))]))
        }
        func mapped(_ values: [TLAValue: TLAValue]) throws -> Data {
            try CanonicalBinaryState.mappingUpstreamValues(temp(values), constants: [], variants: variants)
        }
        let upstream = [p1: .constant("defaultInitValue"), p2: p3, p3: .set([p1, p2])]
        let ported = [p1: Temporary.notAssigned.tlaValue, p2: Temporary.owner(.three).tlaValue,
                      p3: Temporary.peersToCheck([.one, .two]).tlaValue]
        #expect(try mapped(upstream) == temp(ported))
        // An owner and the set holding only that process stay apart, as do the empty set and the default.
        #expect(try mapped([p1: p2]) != mapped([p1: .set([p2])]))
        #expect(try mapped([p1: .set([])]) != mapped([p1: .constant("defaultInitValue")]))
        #expect(try mapped([p1: .set([])]) == temp([p1: Temporary.peersToCheck([]).tlaValue]))
        for unexpected: TLAValue in [.int(1), .string("p1"), .tuple([p1]), .bool(true)] {
            #expect(throws: CanonicalBinaryState.CodingError.malformed) { try mapped([p1: unexpected]) }
        }
    }

    @Test func everyVariantCaseMustMatchAndHaveItsOwnTag() throws {
        let variants: [String: PortCatalog.UntaggedVariant] = [
            "temp": .init(at: [.values], cases: [.named("none"): "none", .modelValue: "owner", .set: "peers"])]
        var seen: [String: Set<PortCatalog.UntaggedVariant.Kind>] = [:]
        _ = try CanonicalBinaryState.mappingUpstreamValues(
            CanonicalBinaryState.encode(state([("temp", .function([.constant("p1"): .set([])]))])),
            constants: [], variants: variants, values: [:], seen: &seen)
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence(
            "variant cases of temp never matched: [\"none\", \"owner\"]")) {
            try CanonicalBinaryState.requireEveryVariantCase(variants, seen: seen)
        }
        _ = try CanonicalBinaryState.mappingUpstreamValues(
            CanonicalBinaryState.encode(state([("temp", .function([.constant("p1"): .constant("none"),
                                                                   .constant("p2"): .constant("p1")]))])),
            constants: [], variants: variants, values: [:], seen: &seen)
        try CanonicalBinaryState.requireEveryVariantCase(variants, seen: seen)
        // Two payload-free cases with one tag would make two upstream values one.
        let shared: [String: PortCatalog.UntaggedVariant] = [
            "temp": .init(at: [.values], cases: [.named("none"): "empty", .named("null"): "empty"])]
        #expect(throws: CanonicalBinaryState.CodingError.malformed) {
            try CanonicalBinaryState.mappingUpstreamValues(
                CanonicalBinaryState.encode(state([("temp", .function([.constant("p1"): .constant("none")]))])),
                constants: [], variants: shared)
        }
    }

    @Test func untaggedBufferValuesBecomeThePortsCases() throws {
        let ports = publishedPorts()
        let tuples = try #require(ports.referenceTuples["mc-write-through-cache"])
        let variants = try #require(ports.referenceVariants["mc-write-through-cache"])
        let read: TLAValue = .record(["adr": .constant("a1"), "op": .string("Rd")])
        func request(_ value: TLAValue) -> TLAValue { .record(["tag": .string("request"), "values": .tuple([value])]) }
        func reply(_ value: TLAValue) -> TLAValue { .record(["tag": .string("reply"), "values": .tuple([value])]) }
        let source = try state([
            ("buf", .function([.constant("p1"): read, .constant("p2"): .constant("NoVal")])),
            ("memInt", .tuple([.constant("p1"), read])),
            ("memQ", .tuple([.tuple([.constant("p1"), read])]))])
        let ported = try state([
            ("buf", .function([.constant("p1"): request(read), .constant("p2"): reply(.constant("NoVal"))])),
            ("memInt", .record(["message": request(read), "process": .constant("p1")])),
            ("memQ", .tuple([.record(["process": .constant("p1"), "request": read])]))])
        let swapped = try state([
            ("buf", .function([.constant("p1"): request(read), .constant("p2"): reply(.constant("NoVal"))])),
            ("memInt", .record(["message": reply(read), "process": .constant("p1")])),
            ("memQ", .tuple([.record(["process": .constant("p1"), "request": read])]))])
        let mapped = try CanonicalBinaryState.mappingUpstreamValues(
            CanonicalBinaryState.mappingUpstreamTuples(CanonicalBinaryState.encode(source), layouts: tuples),
            constants: [], variants: variants)
        #expect(try mapped == CanonicalBinaryState.encode(ported))
        #expect(try mapped != CanonicalBinaryState.encode(swapped))
        let unclassified = try state([("buf", .function([.constant("p1"): .int(1)])), ("memInt", .tuple([.constant("p1"), read])),
                                      ("memQ", .tuple([]))])
        #expect(throws: CanonicalBinaryState.CodingError.malformed) {
            try CanonicalBinaryState.mappingUpstreamValues(
                CanonicalBinaryState.mappingUpstreamTuples(CanonicalBinaryState.encode(unclassified), layouts: tuples),
                constants: [], variants: variants)
        }
    }

    @Test func nanoViewLedgersBecomeThePortsCases() throws {
        let ports = publishedPorts()
        let tuples = try #require(ports.referenceTuples["nano-small"])
        let variants = try #require(ports.referenceVariants["nano-small"])
        func view(_ value: TLAValue) throws -> Data {
            try CanonicalBinaryState.encode(state([("View", value)]), viewed: true)
        }
        let block: TLAValue = .record(["block": .record(["type": .string("genesis")]),
                                       "signature": .record(["data": .constant("h1")])])
        let received: TLAValue = .function([.constant("n1"): .set([])])
        let source = try view(.tuple([
            .function([.constant("n1"): .function([.constant("h1"): block, .constant("h2"): .constant("NoBlockVal")])]),
            received]))
        let ported = try view(.record([
            "ledgers": .function([.constant("n1"): .function([
                .constant("h1"): .record(["tag": .string("signed"), "values": .tuple([block])]),
                .constant("h2"): .record(["tag": .string("absent")])])]),
            "received": received]))
        let mapped = try CanonicalBinaryState.mappingUpstreamValues(
            CanonicalBinaryState.mappingUpstreamTuples(source, layouts: tuples), constants: [], variants: variants)
        #expect(mapped == ported)
        #expect(CanonicalBinaryState.isView(mapped))
        let otherConstant = try view(.tuple([.function([.constant("n1"): .function([.constant("h1"): .constant("NoHashVal")])]),
                                             received]))
        #expect(throws: CanonicalBinaryState.CodingError.malformed) {
            try CanonicalBinaryState.mappingUpstreamValues(
                CanonicalBinaryState.mappingUpstreamTuples(otherConstant, layouts: tuples), constants: [], variants: variants)
        }
    }

    @Test func apalacheStringsBecomeTheSpecsConstants() throws {
        let constants = try #require(publishedPorts().referenceConstants["ap-acp-sb"])
        let member = TLAValue.string("p1_OF_PARTICIPANT")
        let source = try state([("participant", .function([member: .record(["decision": .string("undecided"), "vote": .string("yes")])]))])
        let ported = try state([("participant", .function([member: .record(["decision": .constant("undecided"), "vote": .constant("yes")])]))])
        let mapped = try CanonicalBinaryState.mappingUpstreamValues(CanonicalBinaryState.encode(source), constants: constants, variants: [:])
        #expect(try mapped == CanonicalBinaryState.encode(ported))
        #expect(try mapped != CanonicalBinaryState.encode(source))
        let keyed = try state([("coordinator", .function([.string("yes"): .bool(true)]))])
        #expect(throws: CanonicalBinaryState.CodingError.malformed) {
            try CanonicalBinaryState.mappingUpstreamValues(CanonicalBinaryState.encode(keyed), constants: constants, variants: [:])
        }
        let merged = try state([("votes", .set([.string("yes"), .constant("yes")]))])
        #expect(throws: CanonicalBinaryState.CodingError.malformed) {
            try CanonicalBinaryState.mappingUpstreamValues(CanonicalBinaryState.encode(merged), constants: constants, variants: [:])
        }
    }

    @Test func stutteringTopTakesThePortsTag() throws {
        let values = try #require(publishedPorts().referenceValues["auxiliary-lockhs"])
        let top = try state([("s", .record(["top": .string("top")]))])
        let idle = try state([("s", .record(["id": .string("top")]))])
        let acquiring = try state([("s", .record(["id": .string("l1"), "ctxt": .int(1), "val": .int(1)]))])
        let mapped = try CanonicalBinaryState.mappingUpstreamValues(CanonicalBinaryState.encode(top), constants: [],
                                                                    variants: [:], values: values)
        #expect(try mapped == CanonicalBinaryState.encode(idle))
        let unchanged = try CanonicalBinaryState.mappingUpstreamValues(CanonicalBinaryState.encode(acquiring), constants: [],
                                                                       variants: [:], values: values)
        #expect(try unchanged == CanonicalBinaryState.encode(acquiring))
    }

    @Test("a value the table leaves alone may not equal one of its outputs")
    func unlistedValueMayNotEqualATableOutput() throws {
        let values: [String: [TLAValue: TLAValue]] = ["x": [.string("a"): .string("b")]]
        func mapped(_ value: TLAValue) throws -> Data {
            try CanonicalBinaryState.mappingUpstreamValues(CanonicalBinaryState.encode(state([("x", value), ("y", .int(0))])),
                                                           constants: [], variants: [:], values: values)
        }
        // Upstream starts at "a"; a port mutated to start at "b" would compare equal if "b" passed untouched.
        #expect(try mapped(.string("a")) == CanonicalBinaryState.encode(state([("x", .string("b")), ("y", .int(0))])))
        #expect(throws: CanonicalBinaryState.CodingError.malformed) { try mapped(.string("b")) }
        #expect(throws: CanonicalBinaryState.CodingError.malformed) { try mapped(.tuple([.string("b")])) }
        // A legitimate table: its outputs never occur in upstream's values.
        #expect(try mapped(.string("c")) == CanonicalBinaryState.encode(state([("x", .string("c")), ("y", .int(0))])))
        #expect(try mapped(.tuple([.string("a"), .string("c")]))
            == CanonicalBinaryState.encode(state([("x", .tuple([.string("b"), .string("c")])), ("y", .int(0))])))
        // A composite built from mapped children may not equal an output either.
        let nested: [String: [TLAValue: TLAValue]] = ["x": [.string("a"): .string("b"), .string("c"): .tuple([.string("b")])]]
        #expect(throws: CanonicalBinaryState.CodingError.malformed) {
            try CanonicalBinaryState.mappingUpstreamValues(CanonicalBinaryState.encode(state([("x", .tuple([.string("a")]))])),
                                                           constants: [], variants: [:], values: nested)
        }
    }

    @Test("upstream's own model value of a listed constant name is malformed")
    func upstreamModelValueOfAConstantNameIsMalformed() throws {
        func mapped(_ value: TLAValue) throws -> Data {
            try CanonicalBinaryState.mappingUpstreamValues(CanonicalBinaryState.encode(state([("x", value)])),
                                                           constants: ["p"], variants: [:])
        }
        #expect(try mapped(.string("p")) == CanonicalBinaryState.encode(state([("x", .constant("p"))])))
        #expect(try mapped(.constant("q")) == CanonicalBinaryState.encode(state([("x", .constant("q"))])))
        #expect(throws: CanonicalBinaryState.CodingError.malformed) { try mapped(.constant("p")) }
        #expect(throws: CanonicalBinaryState.CodingError.malformed) { try mapped(.tuple([.string("p"), .constant("p")])) }
    }

    @Test("upstream's one pc splits into the backup transaction manager's three positions")
    func programCounterSplitsByProcess() throws {
        let scenario = BackupTransactionManagerChecks.threeManagers.request
        let projection = try #require(try withPublishedPorts { try renderCorpusValidation(scenario).positionProjection })
        #expect(projection.processes.map(\.name) == ["RManager", "TManager", "BTManager"])
        #expect(projection.processes.map(\.native) == ["position_RManager", "position_TManager", "position_BTManager"])
        let counter = try #require(publishedPorts().referenceCounters["two-phase-btm"])
        let split = try projection.splitting(counter)
        let machine = try #require(try scenario.initialMachines().first)
        let native = try CanonicalBinaryState.encode(machine.formalProjection(of: machine.snapshot))

        let managers: [TLAValue] = [.constant("rm1"), .constant("rm2"), .constant("rm3")]
        func upstream(_ pc: [TLAValue: TLAValue]) throws -> Data {
            try CanonicalBinaryState.encode(state([
                ("rmState", .function(Dictionary(uniqueKeysWithValues: managers.map { ($0, .string("working")) }))),
                ("tmState", .string("init")),
                ("pc", .function(pc)),
            ]))
        }
        var start = Dictionary(uniqueKeysWithValues: managers.map { ($0, TLAValue.string("RS")) })
        start[0] = "TS"
        start[10] = "BTS"
        #expect(try CanonicalBinaryState.splittingCounter(upstream(start), split) == native)

        var swapped = start
        swapped[0] = "BTS"
        swapped[10] = "TS"
        #expect(try CanonicalBinaryState.splittingCounter(upstream(swapped), split) != native)
        var unclaimed = start
        unclaimed[20] = "TS"
        var missing = start
        missing[10] = nil
        for pc in [unclaimed, missing] {
            #expect(throws: ValidationEvidenceComparisonError.self) {
                try CanonicalBinaryState.splittingCounter(upstream(pc), split)
            }
        }
        let wrong = try projection.splitting(.init(ids: ["TManager": 1, "BTManager": 10]))
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("upstream pc: no id 1 for TManager")) {
            try CanonicalBinaryState.splittingCounter(upstream(start), wrong)
        }
        let unmapped: [[String: TLAValue]] = [
            ["TManager": 0],
            ["TManager": 0, "BTManager": 10, "RManager": 1],
            ["TManager": 0, "BTManager": 10, "Backup": 11],
        ]
        for ids in unmapped {
            #expect(throws: EvidenceFormatError.self) { try projection.splitting(.init(ids: ids)) }
        }
    }

    @Test func disruptorSlotsBecomeThePortsCases() throws {
        let variants = try #require(publishedPorts().referenceVariants["disruptor-spmc"])
        func ringbuffer(_ slots: [TLAValue]) throws -> TLAStateProjection {
            try state([("ringbuffer", .record(["slots": .function(Dictionary(uniqueKeysWithValues:
                slots.enumerated().map { (TLAValue.int($0.offset), $0.element) }))]))])
        }
        func written(_ sequence: Int) -> TLAValue { .record(["tag": .string("written"), "values": .tuple([.int(sequence)])]) }
        let empty: TLAValue = .record(["tag": .string("empty")])
        let mapped = try CanonicalBinaryState.mappingUpstreamValues(
            CanonicalBinaryState.encode(ringbuffer([.int(0), .constant("NULL")])), constants: [], variants: variants)
        #expect(try mapped == CanonicalBinaryState.encode(ringbuffer([written(0), empty])))
        #expect(try mapped != CanonicalBinaryState.encode(ringbuffer([empty, written(0)])))
        #expect(throws: CanonicalBinaryState.CodingError.malformed) {
            try CanonicalBinaryState.mappingUpstreamValues(
                CanonicalBinaryState.encode(ringbuffer([.string("0")])), constants: [], variants: variants)
        }
    }

    @Test("Disruptor's shared Advance and Access become each process's own next step")
    func programCounterLabelsBecomeEachProcessesSteps() throws {
        let scenario = DisruptorSPMCChecks.upstream.request
        let projection = try #require(try withPublishedPorts { try renderCorpusValidation(scenario).positionProjection })
        let split = try projection.splitting(try #require(publishedPorts().referenceCounters["disruptor-spmc"]))
        let machine = try #require(try scenario.initialMachines().first)
        let start = try machine.formalProjection(of: machine.snapshot)
        let native = try CanonicalBinaryState.encode(start)
        let shared = start.entries.filter { !$0.token.description.hasPrefix("position_") }
        func upstream(_ pc: [TLAValue: TLAValue]) throws -> Data {
            try CanonicalBinaryState.encode(state(shared.map { ($0.token.description, $0.value) } + [("pc", .function(pc))]))
        }
        var pc: [TLAValue: TLAValue] = [.constant("w"): "Advance"]
        for reader in ["r1", "r2", "r3"] { pc[.constant(reader)] = "Advance" }
        #expect(try CanonicalBinaryState.splittingCounter(upstream(pc), split) == native)
        var writing = pc
        writing[.constant("w")] = "Access"
        #expect(try CanonicalBinaryState.splittingCounter(upstream(writing), split) != native)
        var unknown = pc
        unknown[.constant("r1")] = "BeginRead"
        #expect(throws: ValidationEvidenceComparisonError.self) {
            try CanonicalBinaryState.splittingCounter(upstream(unknown), split)
        }
        let misnamed: [[String: [String: String]]] = [
            ["Writer": ["Advance": "BeginRead"]],
            ["Writer": ["Advance": "BeginWrite", "Access": "BeginWrite"]],
            ["Copier": ["Advance": "BeginWrite"]],
        ]
        for labels in misnamed {
            #expect(throws: EvidenceFormatError.self) { try projection.splitting(.init(labels: labels)) }
        }
    }

    @Test("Slush's pc splits into two families and the client process at its string id")
    func programCounterSplitsFamilies() throws {
        let scenario = try SlushChecks.slushSmall.request
        let projection = try #require(try withPublishedPorts { try renderCorpusValidation(scenario).positionProjection })
        let split = try projection.splitting(try #require(publishedPorts().referenceCounters["slush-small"]))
        let machine = try #require(try scenario.initialMachines().first)
        let start = try machine.formalProjection(of: machine.snapshot)
        let native = try CanonicalBinaryState.encode(start)

        var pc: [TLAValue: TLAValue] = ["ClientRequest": "ClientRequestLoop"]
        for index in 1...3 {
            pc[.constant("q\(index)")] = "QueryReplyLoop"
            pc[.constant("l\(index)")] = "RequireColorAssignment"
        }
        let shared = start.entries.filter { !$0.token.description.hasPrefix("position_") }
        func upstream(_ pc: [TLAValue: TLAValue]) throws -> Data {
            try CanonicalBinaryState.encode(state(shared.map { ($0.token.description, $0.value) } + [("pc", .function(pc))]))
        }
        #expect(try CanonicalBinaryState.splittingCounter(upstream(pc), split) == native)
        var moved = pc
        moved[.constant("l1")] = "QueryReplyLoop"
        moved[.constant("q1")] = "RequireColorAssignment"
        #expect(try CanonicalBinaryState.splittingCounter(upstream(moved), split) != native)
        #expect(throws: EvidenceFormatError.self) {
            try projection.splitting(.init(ids: ["ClientRequest": "ClientRequest", "SlushLoop": "l1"]))
        }
    }

    private func state(_ bindings: [(String, TLAValue)]) throws -> TLAStateProjection {
        try TLAStateProjection(validating: bindings.map { name, value in
            TLAStateProjection.Entry(token: try #require(TLAStateProjection.Token(validating: name)), value: value)
        })
    }
}
