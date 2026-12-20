import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum SimpleMathChecks {
    private typealias Module = SimpleMathModel

    private static func run(_ name: String, _ configuration: Module.Configuration) -> PortAssumptionCheck {
        .init(name, model: Module._modelDeclarationName, compilationIdentity: Module._compilationIdentity,
              configuration: configuration, evaluate: Module.evaluateAssumptions(configuration:))
    }

    package static let published = run("Upstream", .init(a: .a, b: .b, c: .c, d: .d, e: .e, f: .f, g: .g))
    package static let repeatedAtom = run("RepeatedAtom", .init(a: .a, b: .a, c: .c, d: .d, e: .e, f: .f, g: .g))
}
