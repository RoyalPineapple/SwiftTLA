import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// Copies of an owned member, keyed by `MemberID`, in TLA+: the property is a function from the ids it holds to each
/// copy's record, and the ids come from a pool of model values, sized as `#check(..., copies:)` sizes it.
struct OwnedCopiesExportTests {
    @Test func copiesAreAFunctionOverAPoolOfIds() throws {
        let module = try OwnedMemberExportTests.model("ExportHub", copies: ["lights": 2]).exported()
        #expect(module.tla.contains("CONSTANT ExportLightIDs\n"))
        #expect(module.tla.contains("/\\ lights = <<>>"))
        #expect(module.tla.contains("\\E id \\in ExportLightIDs : toggle(id)"))
        #expect(module.configuration.contains("CONSTANT ExportLightIDs = {ExportLight1, ExportLight2}\n"))
        // Without a bound the configuration leaves the pool to whoever runs TLC.
        let open = try OwnedMemberExportTests.model("ExportHub").exported().configuration
        #expect(open.contains("\\* CONSTANT ExportLightIDs = (give a set of model values)\n"))
    }

    @Test(arguments: ["", ", sender id: MemberID<ExportLight>", ", from id: MemberID<ExportHub>"])
    func theHandlerOfCopiesIsToldWhichCopySpoke(_ sender: String) throws {
        let messages = try OwnedMemberExportTests.refusals(
            replacing: "lightSaid(_ output: ExportLight.Output, from id: MemberID<ExportLight>)",
            with: "lightSaid(_ output: ExportLight.Output\(sender))")
        #expect(messages.contains(
            "An `@Outputs(of:)` method of copies takes the output and the copy's id: `(_ output: Out, from id: MemberID<ExportLight>)`."),
            "\(messages)")
    }

    @Test func aCopyIsMadeOrTakenOutWhole() throws {
        let messages = try OwnedMemberExportTests.refusals(replacing: "lights[id] = ExportLight()", with: "lights[id] = lights[id]")
        #expect(messages.contains("Change `lights` with `lights[id] = ExportLight()` or `lights[id] = nil`."), "\(messages)")
    }
}

extension CheckedOutputTLCTests {
    /// Hand-derived: each id is unpaired, off or on, so n ids make 3^n states, as the Swift checker finds.
    @Test func copiesTakeEveryIdOfThePool() throws {
        for (ids, states) in [(1, 3), (3, 27)] {
            _ = try graph(OwnedMemberExportTests.model("ExportHub", copies: ["lights": ids]), count: states)
        }
        let two = try graph(OwnedMemberExportTests.model("ExportHub", copies: ["lights": 2]), count: 9)
        #expect(try two == composed("ExportHub", two))
        print("Semantic probe · owned-copies-take-every-id · TLC=3, 9 and 27 states for 1, 2 and 3 ids, exact labeled edges for 2")
    }
}

extension OwnedCopiesExportTests {
    @Test func aRefinementSharesThePoolOfTheMappedMember() throws {
        let source = """
            @TLAModel struct Bulb {
                private(set) var lit = false
                @Action mutating func light() { lit = true }
            }
            @TLAModel struct Small {
                @Owned private(set) var lights: [MemberID<Bulb>: Bulb] = [:]
                @Action mutating func add(_ id: MemberID<Bulb>) throws {
                    try #when(lights[id] == nil)
                    lights[id] = Bulb()
                }
            }
            @TLAModel struct Large {
                @Owned private(set) var bulbs: [MemberID<Bulb>: Bulb] = [:]
                @Action mutating func add(_ id: MemberID<Bulb>) throws {
                    try #when(bulbs[id] == nil)
                    bulbs[id] = Bulb()
                }
                @Refinement var small: Small { Small(lights: bulbs) }
            }
            """
        let result = Gate.check(source: source, file: "Lights.swift", copies: ["bulbs": 2])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let exported = try #require(result.models.last).exported()
        #expect(exported.tla.contains("lights <- bulbs"))
        #expect(exported.tla.contains("BulbIDs <- BulbIDs"))
        #expect(exported.configuration.contains("CONSTANT BulbIDs = {Bulb1, Bulb2}"))
    }
}
