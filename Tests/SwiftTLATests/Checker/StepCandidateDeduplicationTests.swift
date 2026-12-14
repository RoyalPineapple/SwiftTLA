import SwiftTLA
import Testing

@Suite("Candidates of one step are kept once, hashed once, and compared only on equal hashes")
struct StepCandidateDeduplicationTests {
    private final class Tally {
        var hashes = 0
        var comparisons = 0
    }

    /// Equal by `value`; hashed by `bucket` alone, so a test chooses which candidates collide.
    private struct Probe: Hashable {
        let value: Int
        let bucket: Int
        let tally: Tally

        static func == (left: Probe, right: Probe) -> Bool {
            left.tally.comparisons += 1
            return left.value == right.value
        }

        func hash(into hasher: inout Hasher) {
            tally.hashes += 1
            hasher.combine(bucket)
        }
    }

    private typealias Candidates = _NativeMachineOperations.CandidateSet<Probe>

    private func insertions(_ values: [Int], bucket: (Int) -> Int, tally: Tally) -> [Bool] {
        var candidates = Candidates()
        return values.map { candidates.insert(Probe(value: $0, bucket: bucket($0), tally: tally)) }
    }

    @Test("one candidate is kept without being hashed or compared")
    func singleCandidate() {
        let tally = Tally()
        #expect(insertions([7], bucket: { $0 }, tally: tally) == [true])
        #expect(tally.hashes == 0 && tally.comparisons == 0)
    }

    @Test("a repeat of the only earlier candidate is dropped")
    func secondCandidateRepeatsFirst() {
        let tally = Tally()
        #expect(insertions([7, 7, 8, 7], bucket: { $0 }, tally: tally) == [true, false, true, false])
    }

    @Test("below the scan limit, repeats are dropped and every candidate is hashed once")
    func fewCandidates() {
        let tally = Tally()
        let values = [1, 2, 1, 3, 4, 2, 5, 6, 7, 8, 8]
        #expect(insertions(values, bucket: { $0 }, tally: tally)
            == [true, true, false, true, true, false, true, true, true, true, false])
        #expect(tally.hashes == values.count)
        // Distinct hashes are never compared; each repeat is compared with its one earlier copy.
        #expect(tally.comparisons == 3)
    }

    @Test("past the scan limit and across table growth, repeats are dropped and nothing is hashed again")
    func manyCandidates() {
        let tally = Tally()
        let distinct = Array(0..<100)
        let values = distinct + distinct.reversed() + [42, 100, 8, 9, 101]
        let expected = distinct.map { _ in true } + distinct.map { _ in false } + [false, true, false, false, true]
        #expect(insertions(values, bucket: { $0 &* 7_919 }, tally: tally) == expected)
        #expect(tally.hashes == values.count)
        #expect(tally.comparisons == 103)
    }

    @Test("candidates with equal hashes are told apart by equality on both sides of the scan limit")
    func collidingHashes() {
        for count in [3, 8, 9, 40] {
            let tally = Tally()
            let distinct = Array(0..<count)
            let values = distinct + [0, count - 1, count]
            let expected = distinct.map { _ in true } + [false, false, true]
            #expect(insertions(values, bucket: { _ in 1 }, tally: tally) == expected, "count \(count)")
            #expect(tally.hashes == values.count, "count \(count)")
        }
    }
}
