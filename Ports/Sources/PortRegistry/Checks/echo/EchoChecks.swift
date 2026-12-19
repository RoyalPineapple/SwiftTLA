import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum EchoChecks {
    package typealias Run = PortCheck<EchoModel.Machine>

    package static var mcEcho: Run {
        get throws {
            .init("MCEcho", configuration: .init(nodes: [.a, .b, .c], initiator: .a, edges: [
                .init(first: .a, second: .b), .init(first: .b, second: .a),
                .init(first: .a, second: .c), .init(first: .c, second: .a),
                .init(first: .b, second: .c), .init(first: .c, second: .b)
            ]), checking: [.TypeOK, .AncestorProperties, .__pcal_assert_0, .__pcal_assert_1])
        }
    }
}
