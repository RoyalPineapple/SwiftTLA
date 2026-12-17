import Foundation
@testable import SwiftTLACompiler
import Testing

private var traversalBenchmarkRequested: Bool {
    ProcessInfo.processInfo.environment["SWIFTTLA_TRAVERSAL_BENCHMARK"] == "1"
}

/// `SWIFTTLA_TRAVERSAL_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --filter TraversalVariantBenchmarkTests`
/// prints one raw wall time for each sample. Count allocations with Instruments on the same filter.
@Suite(.serialized)
struct TraversalVariantBenchmarkTests {
    @Test("Raw read and rewrite times of the three traversals", .enabled(if: traversalBenchmarkRequested),
          arguments: TraversalShape.allCases, [IRStructuralMode.read, .rewrite])
    func samples(shape: TraversalShape, mode: IRStructuralMode) throws {
        let term = shape.term()
        let repetitions = shape == .shallow ? 20_000 : 200
        let variants = TraversalVariant.allCases
        var visits = 0
        var expectedVisits: Int?
        let visitor = TraversalVisitor(observe: { _, _ in visits += 1 }, operand: { value, _ in value &+ 1 })
        for sample in 0...7 {
            // Rotate the order so that no variant always runs first. Sample zero only warms up.
            for offset in variants.indices {
                let variant = variants[(sample + offset) % variants.count]
                visits = 0
                let start = ContinuousClock.now
                for _ in 0..<repetitions { _ = try variant.traverse(term, mode: mode, visitor: visitor) }
                let elapsed = ContinuousClock.now - start
                #expect(visits == expectedVisits ?? visits)
                expectedVisits = visits
                if sample > 0 {
                    print("traversal-benchmark shape=\(shape) mode=\(mode) variant=\(variant) sample=\(sample)",
                        "position=\(offset) repetitions=\(repetitions) visits=\(visits) time=\(elapsed)")
                }
            }
        }
    }
}
