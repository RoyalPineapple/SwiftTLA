import Foundation
import SplitGenCore
import Testing

/// The generator writes, for the small deli, the same models as the hand-made split in `Systems/SmallDeli/Split/`.
@Suite struct SmallDeliGoldenTests {
    static let system = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Systems/SmallDeli")

    @Test(arguments: ["KitchenStandIn.swift", "DeliWithKitchenStandIn.swift", "KitchenHarness.swift"])
    func generatedPieceMatchesHandMadeSplit(_ name: String) throws {
        let files = try generatedFiles(Self.system)
        let generated = try #require(files.first { $0.name == name })
        let expected = try String(contentsOf: Self.system.appendingPathComponent("Split/" + name), encoding: .utf8)
        #expect(tokens(generated.text) == tokens(expected), "\(name):\n\(generated.text)")
    }

    @Test func oneWallIsFound() throws {
        let walls = SplitGen.generate(try sources(in: Self.system))
        #expect(walls.map { "\($0.holder).\($0.member)" } == ["Deli.kitchen"])
    }
}
