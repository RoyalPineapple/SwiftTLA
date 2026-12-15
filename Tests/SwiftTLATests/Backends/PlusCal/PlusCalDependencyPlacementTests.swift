import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct PlusCalDependencyPlacementTests {
    @Test("Only actual references pull late declarations into the translation", arguments: [false, true])
    func keepsCommentsAndStringsOutOfDependencyNames(usesTrivia: Bool) throws {
        let selection = "Used == Helper"
        let implementation = "Helper == TRUE"
        let unreferenced = ["TypedLabel == TRUE", "LegacyLabel == TRUE", "CommentLabel == TRUE"]
        let use = usesTrivia ? "\\* CommentLabel\n  Next == Used" : "Next == Used"
        let outsideSelection = usesTrivia ? "(* authored layout *)\n  Used  == Helper" : selection
        let body: [TLAModuleSource.Section] = [
            .declaration("Quoted == \"TypedLabel\""),
            .rendered("Legacy == \"LegacyLabel\""),
            .trivia("\\* CommentLabel"),
            .rendered(implementation),
            .rendered(selection),
            .rendered(use)
        ] + unreferenced.map(TLAModuleSource.Section.rendered)

        let result = try PlusCalTranslationSection.split(body: body, before: [],
            after: [outsideSelection, implementation] + unreferenced)
        #expect(result.after == unreferenced)
        #expect(result.translation.filter { !$0.text.isEmpty }.map(\.text) == [
            "Quoted == \"TypedLabel\"", "Legacy == \"LegacyLabel\"", "\\* CommentLabel", implementation, selection, use
        ])
    }

    @Test("A qualified reference depends on the instance declaration")
    func keepsTheQualifierRatherThanAnUnrelatedLocalDefinition() throws {
        let instance = try TLAModuleSource.Section.instance("Copy", of: "Target", bindings: [])
        let unrelated = "Property == FALSE"
        let result = try PlusCalTranslationSection.split(
            body: [instance, .declaration("Next == Copy!Property"), .rendered(unrelated)],
            before: [], after: [instance.text, unrelated])
        #expect(result.after == [unrelated])
        #expect(result.translation.filter { !$0.text.isEmpty }.map(\.text) == [instance.text, "Next == Copy!Property"])
    }

    @Test
    func keepsOnlyTheReferencedLocalDefinitionInTheTranslation() throws {
        let used = "LOCAL Used == TRUE"
        let unused = "LOCAL Unused == TRUE"
        let authoredUnused = "LOCAL Unused  == TRUE"
        let next = "Next == Used"
        let result = try PlusCalTranslationSection.split(body: [.rendered(used), .rendered(unused), .rendered(next)],
            before: [], after: ["LOCAL Used  == TRUE", authoredUnused])

        #expect(result.after == [authoredUnused])
        #expect(result.translation.filter { !$0.text.isEmpty }.map(\.text) == [used, next])
    }
}
