final class ApplicationCounter {
    private var value = 0

    func advance() { value += 1 }
}

@MainActor
func advanceOnMainActor(_ counter: ApplicationCounter) { counter.advance() }

nonisolated func advanceWithoutActor(_ counter: ApplicationCounter) { counter.advance() }
