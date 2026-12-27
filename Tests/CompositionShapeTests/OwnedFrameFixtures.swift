import SwiftTLA
import SwiftTLAMacros

// As in CheckedFramedRead, save the read across a procedure that overwrites its source.
@TLAModel
struct OwnedFrameReader {
    fileprivate(set) var value = 2
    private(set) var observed = 0

    @Process private static func run() async throws {
        let saved = try await sample()
        try await replace(9)
        try await record(saved)
    }

    private mutating func replace(_ replacement: Int) async { await write(replacement) }
    @Step private func sample() -> Int { value }
    @Step private mutating func write(_ replacement: Int) { value = replacement }
    @Step private mutating func record(_ saved: Int) { observed = saved }
}

@TLAModel
struct OwnedFrameHolder {
    @Owned private(set) var reader = OwnedFrameReader()
    private(set) var accepted = false

    @Action mutating func acknowledge() { accepted = true }
}

extension OwnedFrameHolder {
    /// A second concrete snapshot for the saved-local comparison, outside the declared initial set.
    mutating func seedForFrameTest(_ value: Int) { reader.value = value }
}

@TLAModel
struct OwnedFrameCounter {
    private(set) var offset = 0
    private(set) var recorded = 0

    @Process private static func run() async throws {
        try await begin()
        try await adjusted(7)
        try await finish()
    }

    private mutating func adjusted(_ input: Int) async { await write(input) }
    @Step private func begin() {}
    @Step private mutating func write(_ input: Int) { recorded = input + offset }
    @Step private mutating func finish() { recorded += 1 }

    @Action mutating func setOffset(@In(1...2) offset: Int) { self.offset = offset }
}
