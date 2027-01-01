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
}

extension TupleIdentityCostTests {
    @Test("Generated tuple VIEW checking and capture merge only states with the same projection",
          arguments: ["fields", "evaluated"])
    func generatedViewQuotient(name: String) throws {
        typealias Machine = TupleViewAdmissionModel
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
        typealias Machine = TupleViewAdmissionModel
        let scenario = CheckRequest<Machine>("admission", checking: [], deadlock: nil, view: "evaluated")
        let bad = Machine(offsets: .init(_function: [1: 7]), key: Int.max, omitted: 0)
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
