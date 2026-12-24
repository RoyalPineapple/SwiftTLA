import SwiftTLA
import SwiftTLAMacros

/// Counts how often each value of `input` occurs, one element a step. Each `tally` checks the next count against
/// `limit`, then adds one to the count of the next value before the branches, which read the element it wrote.
/// A count above `limit` disables the step and leaves every variable as it was. A repeat that reaches a count of
/// three divides by zero, which traps in the authored method, so the tests keep every count of three above `limit`.
@Fair
@TLAModel
struct ElementWriteBeforeBranch {
    /// The values are `1` through `width`.
    let width: Int
    let input: [Int]
    let limit: Int

    private(set) var counts: [Int]
    private(set) var cursor: Int = 0
    /// How many values were seen for the first time.
    private(set) var firsts: Int = 0
    /// How many values were seen again.
    private(set) var repeats: Int = 0
    /// Twelve divided by three minus the count of the last repeated value, after it was counted.
    private(set) var last: Int = 0

    init(width: Int, input: [Int], limit: Int) {
        self.width = width
        self.input = input
        self.limit = limit
        counts = Array(repeating: 0, count: width)
    }

    @Assumption var valuesInRange: Bool {
        width >= 0 && (0..<input.count).allSatisfy { index in input[index] >= 1 && input[index] <= width }
    }

    @TLAName("ElementWriteBeforeBranch") @Process
    private static func run() async throws {
        while try await tally() {}
        try await finish()
    }

    // Swift indexes from 0 and the values start at 1, so the value `v` counts at `counts[v - 1]`.
    @Step private mutating func tally() throws -> Bool {
        if cursor < input.count {
            // The guard comes before the first write, so it reads the count the write will make.
            try #when(counts[input[cursor] - 1] + 1 <= limit)
            cursor += 1
            counts[input[cursor - 1] - 1] += 1
            if counts[input[cursor - 1] - 1] == 1 {
                firsts += 1
            } else {
                repeats += 1
                last = 12 / (3 - counts[input[cursor - 1] - 1])
            }
            return true
        } else {
            return false
        }
    }

    // The process ends after one turn that changes no variable.
    @Step private func finish() {}
}
