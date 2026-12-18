enum ContinuationFamilyFixtures {
    static let seed: UInt64 = 0x11_07_C011

    enum Variant: String, CaseIterable, Sendable {
        case plain = "Plain"
        case renamed = "Renamed"
    }

    struct Case: Sendable {
        let pendingTurns: Int
        let initialSaved: Int
        let receiptOffset: Int
        let variant: Variant

        var id: String { "p\(pendingTurns)-\(variant.rawValue.lowercased())" }
        var modelName: String { "ContinuationFamily\(pendingTurns)\(variant.rawValue)" }

        var source: String {
            let declarations = switch variant {
            case .plain: "var count = 0\n    var receipt = 0\n    var finished = false"
            case .renamed: "var finished = false\n    var receipt = 0\n    var count = 0"
            }
            let result = variant == .plain ? "captured" : "handoff"
            let receipt = variant == .plain ? "value + \(receiptOffset)" : "(value + \(receiptOffset))"
            return """
                import SwiftTLA
                import SwiftTLAMacros

                @TLAModel
                struct \(modelName) {
                    \(declarations)
                    @Control var saved = \(initialSaved)

                    @Process
                    static func run() async throws {
                        let \(result) = try await collect()
                        try await accept(\(result))
                        try await finish()
                    }

                    @Step mutating func collect() -> Progress<Int> {
                        if count < \(pendingTurns) {
                            count += 1
                            saved += count
                            return .pending
                        } else {
                            return .completed(saved)
                        }
                    }

                    @Step mutating func accept(_ value: Int) {
                        receipt = \(receipt)
                    }

                    @Step mutating func finish() {
                        finished = true
                    }
                }
                """
        }
    }

    static let cases: [Case] = {
        var draw = seed
        func next() -> Int {
            draw = draw &* 1_664_525 &+ 1_013_904_223
            return Int((draw >> 16) % 7) + 2
        }
        return (0...2).flatMap { pendingTurns in
            let initialSaved = next()
            let receiptOffset = next()
            return Variant.allCases.map { variant in
                Case(pendingTurns: pendingTurns, initialSaved: initialSaved, receiptOffset: receiptOffset, variant: variant)
            }
        }
    }()
}
