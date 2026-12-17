@testable import SwiftTLA
import Testing

struct GeneratedPropertyNameTests {
    @Test("One labelled property keeps its label beside an unlabelled neighbor")
    func keepsPropertyLabels() {
        typealias Machine = LabelledProperty.Machine
        #expect(Machine.formalPropertyNames == [.WithinLimit: "WithinLimit", .Nonnegative: "Nonnegative"])
        #expect(Machine.propertyDisplayNames == [.WithinLimit: "Within the limit", .Nonnegative: "Nonnegative"])
    }

    @Test("An unlabelled property is displayed under its declared name")
    func displaysDeclaredPropertyName() {
        #expect(UpstreamDeclarationNames.Machine.formalPropertyNames == [.Unpublished: "Unpublished"])
        #expect(UpstreamDeclarationNames.Machine.propertyDisplayNames == [.Unpublished: "Unpublished"])
    }
}
