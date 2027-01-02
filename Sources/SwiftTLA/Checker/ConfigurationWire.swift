import Foundation

/// A `#check`'s configuration on its way from the test's own process to the check's process.
///
/// The test's process runs the configuration expression the author wrote and sends its formal values. The check's
/// process rebuilds the configuration from them (`GeneratedModelConfiguration._restored(from:)`) and runs only library
/// code and the checked model. Code in the test file never runs there, so it cannot write a report of its own.
@_documentation(visibility: internal)
public enum _ConfigurationWire {
    private struct Payload: Codable {
        struct Field: Codable {
            let name: String
            let value: TLAValue
        }
        var fields: [Field]?
        var failure: String?
    }

    /// Why the check's process has no configuration to check with.
    public struct Unavailable: Error, CustomStringConvertible {
        public let description: String
    }

    /// Runs `make` in this process and writes its formal values, or why there are none.
    public static func encode<Configuration: GeneratedModelConfiguration>(_ make: () throws -> Configuration) -> String {
        var payload = Payload()
        do {
            let projection = try make().formalParameters()
            payload.fields = projection.entries.map { .init(name: $0.token.description, value: $0.value) }
        } catch {
            payload.failure = "the configuration could not be made: \(error)"
        }
        let data = (try? JSONEncoder().encode(payload)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// The configuration `encode` wrote, rebuilt from its formal values and checked to give the same values back.
    public static func decode<Configuration: GeneratedModelConfiguration>(
        _ wire: String, as _: Configuration.Type = Configuration.self
    ) throws -> Configuration {
        guard let payload = try? JSONDecoder().decode(Payload.self, from: Data(wire.utf8)) else {
            throw Unavailable(description: "the configuration did not reach the check's process")
        }
        if let failure = payload.failure { throw Unavailable(description: failure) }
        let entries = try (payload.fields ?? []).map { field -> TLAStateProjection.Entry in
            guard let token = TLAStateProjection.Token(validating: field.name) else {
                throw Unavailable(description: "the configuration names a setting `\(field.name)` it cannot have")
            }
            return .init(token: token, value: field.value)
        }
        let projection = try TLAStateProjection(validating: entries)
        guard let configuration = try Configuration._restored(from: projection),
              try configuration.formalParameters() == projection else {
            throw Unavailable(description: "\(Configuration.self) cannot be rebuilt from its formal values, so it cannot "
                + "reach the check's process")
        }
        return configuration
    }
}

extension _ConfiguredStarts {
    /// The configuration expression of a `#check`, typed by the model it configures.
    @_documentation(visibility: internal)
    public static func _configurationValue(_ make: @autoclosure () throws -> Configuration) throws -> Configuration {
        try make()
    }

    @_documentation(visibility: internal)
    public static func _configuration(fromWire wire: String) throws -> Configuration {
        try _ConfigurationWire.decode(wire)
    }
}

extension AssumptionModel where Configuration: GeneratedModelConfiguration {
    @_documentation(visibility: internal)
    public static func _assumedConfigurationValue(_ make: @autoclosure () throws -> Configuration) throws -> Configuration {
        try make()
    }

    @_documentation(visibility: internal)
    public static func _assumedConfiguration(fromWire wire: String) throws -> Configuration {
        try _ConfigurationWire.decode(wire)
    }
}
