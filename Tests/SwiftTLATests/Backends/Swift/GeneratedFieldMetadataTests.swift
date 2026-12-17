@testable import SwiftTLA
import Testing

struct GeneratedFieldMetadataTests {
    @Test("Swift, display and formal names of state and configuration fields stay separate")
    func keepsFieldNamesApart() throws {
        typealias State = ThreeNameFields.State
        typealias Configuration = ThreeNameFields.Configuration
        #expect(State.displayNames == [\State.visits: "Visits so far", \State.closed: "closed"])
        #expect(State.fieldIdentities.mapValues(\.swiftName) == [\State.visits: "visits", \State.closed: "closed"])
        #expect(State.fieldIdentities.mapValues(\.formalName) == [\State.visits: "visit_count", \State.closed: "closed"])
        #expect(Configuration.displayNames == [\Configuration.maximum: "Visit limit", \Configuration.enabled: "enabled"])
        #expect(Configuration.fieldIdentities.mapValues(\.swiftName)
            == [\Configuration.maximum: "maximum", \Configuration.enabled: "enabled"])
        #expect(Configuration.fieldIdentities.mapValues(\.formalName)
            == [\Configuration.maximum: "Limit", \Configuration.enabled: "enabled"])

        var machine = try ThreeNameFields.Machine.makeMachine(configuration: .init(maximum: 2, enabled: true))
        try machine.send(.visit)
        let projection = try machine.formalProjection(of: machine.snapshot)
        let formal = try #require(TLAStateProjection.Token(validating: "visit_count"))
        #expect(projection.value(for: formal) == .int(1))
    }

    @Test("One labelled property keeps its label beside an unlabelled neighbor")
    func keepsPropertyLabels() {
        typealias Machine = ThreeNameFields.Machine
        #expect(Machine.formalPropertyNames == [.WithinLimit: "WithinLimit", .Nonnegative: "Nonnegative"])
        #expect(Machine.propertyDisplayNames == [.WithinLimit: "Within the limit", .Nonnegative: "Nonnegative"])
    }

    @Test("An unlabelled property is displayed under its declared name")
    func displaysDeclaredPropertyName() {
        #expect(UpstreamDeclarationNames.Machine.formalPropertyNames == [.Unpublished: "Unpublished"])
        #expect(UpstreamDeclarationNames.Machine.propertyDisplayNames == [.Unpublished: "Unpublished"])
    }
}
