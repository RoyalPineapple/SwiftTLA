@testable import GateModelFixtures
import Testing

/// The models the gate tests read as text are also ordinary authored Swift: `GateModelFixtures` compiles them through
/// `@TLAModel`, as an author's target would.
struct GateModelCompilationTests {
    @Test("The gate tests' models compile through @TLAModel")
    func modelsCompile() {
        #expect(String(describing: Restart.self) == "Restart")
        #expect(String(describing: SharedCounter.self) == "SharedCounter")
    }
}
