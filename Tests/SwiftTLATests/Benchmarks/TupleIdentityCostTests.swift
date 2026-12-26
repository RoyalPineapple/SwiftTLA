import Testing
import SwiftTLA

/// A seen-state key that is a library tuple of formal collections (nano-medium's VIEW) is hashed and compared
/// once per probe. Neither may convert a member to its formal value: that walks every collection in full.
@Suite("Tuple identity cost")
struct TupleIdentityCostTests {
    @Test("Hashing and comparing a Pair of formal dictionaries converts no member to its formal value")
    func pairIdentityConvertsNoMember() {
        let counter = ConversionCounter()
        var ledger = FormalDictionary<CountedInteger, CountedInteger>()
        for index in 0..<100 {
            ledger[CountedInteger(index, counter: counter)] = CountedInteger(index * 2, counter: counter)
        }
        let key = Pair(first: ledger, second: ledger)
        let same = Pair(first: ledger, second: ledger)
        for _ in 0..<10 {
            _ = key.hashValue
            #expect(key == same)
        }
        #expect(counter.count == 0, "construction, hashing and comparing converted \(counter.count) members")
    }

    @Test("The generated checker and capture use formal keys for both tuple views")
    func tupleViewsUseFormalProbeKeys() throws {
        let members = try generatedMemberSources(of: "TupleViewIdentityModel", in: "TupleIdentityCostFixtures.swift")
        // Checking and capture share the visitor. Each view hands over one concrete formal key.
        let dispatch = try #require(members["_visitView"])
        #expect(dispatch.ranges(of: "visitor.visit(identity:").count == 2)
        for index in 0..<2 {
            let key = "__SwiftTLAViewKey\(index)"
            let witness = try #require(members[key])
            #expect(witness.contains("struct \(key): Hashable, Sendable"))
            #expect(witness.contains("let formal: SwiftTLA._NativeViewKey<"))
            #expect(dispatch.ranges(of: "return \(key)(formal: SwiftTLA._NativeViewKey(_view))").count == 1)
        }
        #expect(dispatch.contains(".tupleFields(Self.__swifttlaViewSlots0)"))
        #expect(dispatch.contains(".evaluated(__SwiftTLAViewValue1(value: identity.formal.value))"))
    }

    @Test("A nested tuple VIEW uses formal identity without checking source issues or converting values")
    func tupleViewKeyUsesFormalOperations() {
        typealias Ledger = FormalDictionary<Int, FormalSet<CountedInteger>>
        let conversions = ConversionCounter()
        let sourceReads = ConversionCounter()
        func number(_ value: Int) -> CountedInteger {
            CountedInteger(value, counter: conversions, sourceReads: sourceReads)
        }

        let members = (1...100).map(number)
        var changedMembers = members
        changedMembers[0] = number(-1)
        #expect(Set(members) == Set(changedMembers))

        let ledger: Ledger = [1: FormalSet(members), 2: [number(0)]]
        let sameLedger: Ledger = [2: [number(0)], 1: FormalSet((1...100).reversed().map(number))]
        var differentLedger = sameLedger
        differentLedger[1] = FormalSet(changedMembers)

        let key = _NativeViewKey(Pair(first: ledger, second: ledger))
        let same = _NativeViewKey(Pair(first: sameLedger, second: sameLedger))
        let different = _NativeViewKey(Pair(first: sameLedger, second: differentLedger))
        let seen = [key: 1]
        #expect(key.hashValue == same.hashValue)
        for _ in 0..<10 {
            #expect(seen[same] == 1)
            #expect(seen[different] == nil)
            #expect(key != different)
        }
        #expect(conversions.count == 0)
        #expect(sourceReads.count == 0)

        // The same inputs through public equality exercise the counting witness.
        #expect(key.value == same.value)
        #expect(sourceReads.count > 0)
    }
}

extension TupleIdentityCostTests {
    @Test("Generated tuple VIEW checking and capture merge only states with the same projection",
          arguments: ["fields", "evaluated"])
    func generatedViewQuotient(name: String) throws {
        typealias Machine = TupleViewAdmissionModel.Machine
        let scenario = CheckRequest<Machine>("admission", checking: [], deadlock: nil, view: name)
        let starts = try scenario.initialMachines()
        #expect(starts.count == 4)
        #expect(Set(starts.map(\.snapshot)).count == 4)

        let checked = try scenario.runValidation(initialMachines: starts, maximumStates: 4, checking: scenario.checking,
            stopOnViolation: false, stopOnReachability: false) { _ in }
        #expect(checked.completion == .exhausted)
        #expect(checked.initialStates == 2)
        #expect(checked.states == 2)

        let view = try #require(TLAStateProjection.Token(validating: "View"))
        var seen: Set<TLAValue> = []
        var representatives = 0
        let captured = try scenario.captureValidation(initialMachines: starts, maximumStates: 4, checking: scenario.checking,
            stopOnViolation: false, stopOnReachability: false, fairness: []) { observation in
                guard case .state = observation.event else { return }
                representatives += 1
                if name == "fields" {
                    // Stored fields are projected in canonical key, offsets, omitted order.
                    guard case .tupleFields(let slots) = observation.identity else {
                        Issue.record("Expected field offsets for the stored tuple VIEW")
                        return
                    }
                    #expect(slots == [1, 0])
                    return
                }
                guard case .evaluated(let value) = observation.identity else {
                    Issue.record("Expected an evaluated tuple VIEW for each representative")
                    return
                }
                var collector = _NativeProjectionCollector()
                try collector.field(view, value) { value, sink in try value._visitFormalValue(into: &sink) }
                seen.insert(try #require(try collector.projection().value(for: view)))
            }
        #expect(captured.completion == .exhausted)
        #expect(captured.initialStates == 2)
        #expect(captured.states == 2)
        #expect(representatives == 2)
        guard name == "evaluated" else { return }
        let offsets = TLAValue.function([.int(0): .int(7)])
        #expect(seen == [.tuple([offsets, .int(1)]), .tuple([offsets, .int(2)])])
    }

    @Test("An unchecked refinement snapshot is validated before evaluating its tuple VIEW")
    func rejectsMalformedViewStart() throws {
        typealias Machine = TupleViewAdmissionModel.Machine
        let scenario = CheckRequest<Machine>("admission", checking: [], deadlock: nil, view: "evaluated")
        let bad = Machine._machineForRefinement(.init(offsets: .init(_function: [1: 7]), key: Int.max, omitted: 0))
        let diagnostic = TLAStateProjectionDiagnostic.invalidValue(path: "ZeroBasedSequence requires keys 0..<count")
        #expect(throws: diagnostic) {
            _ = try scenario.runValidation(initialMachines: [bad], maximumStates: 4, checking: scenario.checking,
                stopOnViolation: false, stopOnReachability: false) { _ in Issue.record("An invalid state was admitted") }
        }
        #expect(throws: diagnostic) {
            _ = try scenario.captureValidation(initialMachines: [bad], maximumStates: 4, checking: scenario.checking,
                stopOnViolation: false, stopOnReachability: false, fairness: []) { _ in Issue.record("An invalid state was admitted") }
        }
    }
}
