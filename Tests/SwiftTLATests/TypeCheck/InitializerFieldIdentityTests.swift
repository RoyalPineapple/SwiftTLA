import Testing

struct InitializerFieldIdentityTests {
    @Test("The initializer reads the field it names, not another already initialized Int field")
    func directReadCannotUseAnotherIntField() throws {
        typealias Model = InitializerFieldIdentityModel
        let machines = try Model.Machine.initialMachines()
        #expect(machines.map { [$0.state.origin, $0.state.decoy, $0.state.copied] } == [[3, 4, 3], [4, 4, 4]])
        let selected = Model.State(origin: 3, decoy: 4, copied: 3)
        #expect(try Model.Machine.makeMachine(selected).state == selected)
    }
}
