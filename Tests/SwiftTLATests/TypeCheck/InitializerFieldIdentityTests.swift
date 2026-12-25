import ModelRunSupport
import Testing

struct InitializerFieldIdentityTests {
    @Test("The initializer reads the field it names, not another already initialized Int field")
    func directReadCannotUseAnotherIntField() throws {
        let starts = try ModelRun.starts { InitializerFieldIdentityModel() }
        #expect(starts.map { [$0.state.origin, $0.state.decoy, $0.state.copied] } == [[3, 4, 3], [4, 4, 4]])
    }
}
