import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct LanguageExecutionBoundaryModel {
    private(set) var limit: Int = anyOf(0...1)
    private(set) var key: Int = anyOf(1...2)
    private(set) var table: [Int: Int] = [1: 8]
    private(set) var value = 0

    @Action("pick") mutating func pick() throws {
        let selected = try oneOf(1...limit)
        value = selected
    }

    @Action("read") mutating func read() {
        value = 99
        value = table[key]!
    }

    @Action("guardedRead") mutating func guardedRead() throws {
        try require(key == 1)
        value = table[key]!
    }
}
