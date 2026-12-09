import PortRegistry
import Testing
import UpstreamParity

public struct PublishedPortsScope: SuiteTrait, TestScoping {
    public init() {}

    public func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        try await PortCatalog.$current.withValue(_:operation:file:line:)(publishedPorts(), { try await function() }, #fileID, #line)
    }
}

/// Runs `body` with the published ports registered. A parameterized test computes its arguments
/// before any suite scope is active, so it uses this to read the case registry.
public func withPublishedPorts<Result>(_ body: () throws -> Result) rethrows -> Result {
    try PortCatalog.$current.withValue(publishedPorts(), operation: body)
}
