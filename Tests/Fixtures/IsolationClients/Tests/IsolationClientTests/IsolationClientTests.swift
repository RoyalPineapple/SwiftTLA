import IsolationClient
import Testing

@Test
@MainActor
func checksAndSendsFromMainActor() throws {
    expectCounter(try observeCounter())
}

@Test
func checksAndSendsFromDetachedTask() async throws {
    let observation = try await Task.detached { try observeCounter() }.value
    expectCounter(observation)
}

private nonisolated func expectCounter(_ observation: CounterObservation) {
    #expect(observation.reachedValues == [0, 1, 2])
    #expect(observation.valueAfterSend == 1)
    #expect(observation.propertyHeld)
    #expect(observation.sendMatchedTransition)
}
