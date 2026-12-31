@testable import CheckFixtures
import SwiftTLA
import SwiftTLATesting
import Testing

struct NestedCopiesCheckTests {
    @Test("#check bounds copies held by an owned member by a key path through it")
    func owned() async throws {
        let report = try await #check(NestedCopiesDeli.self, copies: [\.kitchen.cooks: 2])
        #expect(report.outcome == .held)
        #expect(report.copies == ["kitchen.cooks": 2])
        #expect(report.bounds == ["2 kitchen.cooks at once"])
    }

    @Test("#check bounds copies held by a linked member by a key path through its door")
    func linked() async throws {
        let report = try await #check(NestedCopiesLinkedDeli.self, copies: [\.$kitchen.cooks: 2])
        #expect(report.outcome == .held)
        #expect(report.copies == ["kitchen.cooks": 2])
    }

    @Test("The checker names nested copies by their whole path, and refuses the bare name of copies below the top")
    func paths() throws {
        let roles = _CheckedSubject<NestedCopiesDeli>._systemCopyRoles.map(\.role)
        #expect(roles == ["kitchen.cooks"])
        #expect(try _CheckedSubject<NestedCopiesDeli>.initialMachines(copies: ["kitchen.cooks": 2]).isEmpty == false)
        #expect(throws: ModelCompositionError.self) { try _CheckedSubject<NestedCopiesDeli>.initialMachines(copies: ["cooks": 2]) }
        #expect(throws: ModelCompositionError.self) { try _CheckedSubject<NestedCopiesDeli>.initialMachines(copies: [:]) }
    }

    @Test("Two dictionaries with one name and different bounds each deliver fairly to every copy they hold")
    func sameNameDifferentBounds() async throws {
        let report = try await #check(NestedCopiesTower.self, copies: [\.$rings: 2, \.hall.$rings: 1])
        #expect(report.outcome == .held)
        #expect(report.copies == ["rings": 2, "hall.rings": 1])
    }
}
