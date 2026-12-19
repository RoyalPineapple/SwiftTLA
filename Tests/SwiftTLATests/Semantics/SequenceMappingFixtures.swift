import SwiftTLA
import SwiftTLAMacros

/// A stateless model: one assumption maps the positions one through three.
@TLAModel
struct SequenceMappingFixture {
    @Assumption var mapped: Bool { (1...3).map { index in index * 2 } == [2, 4, 6] }
}

/// Initial arrays mapped over one through a configured length, and one step that reads them.
/// The machine computes the initial arrays from the compiled program, which gives the empty array for a length below
/// one; a step builds the author's struct, where Swift's `1...length` needs a length of at least one.
@TLAModel
struct ConfiguredSequenceMapping {
    let length: Int
    let scale: Int

    private(set) var scaled: [Int]
    private(set) var even: [Bool]
    private(set) var total: Int = 0

    init(length: Int, scale: Int) {
        self.length = length
        self.scale = scale
        scaled = (1...length).map { index in index * scale }
        even = (1...length).map { index in index % 2 == 0 }
    }

    @TLAName("ConfiguredSequenceMapping") @Process
    private static func run() async throws {
        try await measure()
    }

    @Step private mutating func measure() {
        total = scaled.count
    }
}
