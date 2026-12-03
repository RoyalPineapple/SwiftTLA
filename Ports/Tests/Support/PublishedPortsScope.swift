import PortRegistry
import Testing
import UpstreamParity

public struct PublishedPortsScope: SuiteTrait, TestScoping {
    public init() {}

    public func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        try await PortCatalog.$current.withValue(_:operation:file:line:)(publishedPorts(), { try await function() }, #fileID, #line)
    }
}
