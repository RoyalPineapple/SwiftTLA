import Testing

struct MappedDictionaryTests {
    @Test("A mapped dictionary is available to later properties as a dictionary")
    func chainedDictionaryLookup() throws {
        var machine = try ChainedDictionaryMapping.Machine.makeMachine()
        try machine.send(.advance)
        #expect(machine.state.copied == [1: true, 2: false])
        try machine.send(.advance)
        #expect(machine.state.copied == [1: false, 2: true])
    }
}
