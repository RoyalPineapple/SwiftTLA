import SwiftTLA
import SwiftTLAMacros

/// Starts from every total function from the configured keys `0..<size` to {0, 1}; with no keys, the one empty
/// function.
@TLAModel
struct ConfiguredFunctionDomainModel {
    let size: Int

    private(set) var values: [Int: Int]

    init(size: Int) {
        self.size = size
        values = #anyOf(Dictionary.all(from: 0..<size, to: Set([0, 1])))
    }

    @Action mutating func keep() throws { try #when(true) }

    @Invariant var total: Bool { Dictionary.all(from: 0..<size, to: Set([0, 1])).contains(values) }
}

extension ConfiguredFunctionDomainModel {
    static func scenarios() throws -> [CheckRequest<Machine>] {
        [
            .init("empty", label: "Empty", configuration: .init(size: 0), checking: [.total]),
            .init("twoKeys", label: "Two keys", configuration: .init(size: 2), checking: [.total])
        ]
    }
}

/// Starts from functions built over the configured keys: one reads its key, the other ignores it.
@TLAModel
struct ConfiguredFunctionMappingModel {
    let size: Int

    private(set) var values: [Int: Int]
    private(set) var constants: [Int: Int]

    init(size: Int) {
        self.size = size
        values = Dictionary(uniqueKeysWithValues: (0..<size).map { key in (key, key + size) })
        constants = Dictionary(uniqueKeysWithValues: (0..<size).map { key in (key, -1) })
    }

    @Action mutating func keep() throws { try #when(true) }
}

extension ConfiguredFunctionMappingModel {
    static func scenarios() throws -> [CheckRequest<Machine>] {
        [
            .init("empty", label: "Empty", configuration: .init(size: 0), checking: []),
            .init("twoKeys", label: "Two keys", configuration: .init(size: 2), checking: [])
        ]
    }
}

enum CollidingFunctionKey: Hashable, TLAValueType {
    case first, second
    static var defaultValue: Self { .first }
    var tlaValue: TLAValue { .int(0) }
    init?(formalValue: TLAValue) {
        guard formalValue == .int(0) else { return nil }
        self = .first
    }
}

/// Asks whether a function belongs to a function space. `candidateFailure` builds its candidate with a division by zero.
@TLAModel
struct FunctionSpaceMembershipModel {
    enum Key: String, CaseIterable { case first, second, third }

    private(set) var result = false
    private(set) var zero = 0

    @Action mutating func accepted() {
        result = Dictionary.all(from: Key.allCases, to: Set([0, 1])).contains([Key.first: 0, Key.second: 0, Key.third: 0])
    }

    @Action mutating func candidateFailure() {
        result = Dictionary.all(from: Key.allCases, to: Set<Int>())
            .contains([Key.first: 1 / zero, Key.second: 1 / zero, Key.third: 1 / zero])
    }
}
