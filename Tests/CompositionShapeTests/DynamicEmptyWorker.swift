import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct DynamicEmptyWorker {
    static let people: Set<Int> = Set(0..<0)
    private(set) var seen: [Int] = []

    @Process private static func run(@In(people) member: Int) async throws {
        try await record(member)
    }

    @Step private mutating func record(_ member: Int) { seen.append(member) }
}
