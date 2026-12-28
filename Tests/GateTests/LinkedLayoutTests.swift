import SwiftTLACheckedModel
import Testing

struct LinkedLayoutTests {
    @Test(arguments: [true, false])
    func storageBelongsToDeclarations(_ shared: Bool) {
        let roles = shared ? ["store"] : ["store", "other"]
        let links = LinkedWire.Routes([
            .init(caller: "first", requirement: "desk", target: roles[0], use: .awaited),
            .init(caller: "second", requirement: "desk", target: shared ? "store" : "other", use: .awaited)
        ])
        let layout = LinkedWire.Layout(members: roles, handlers: [], hasOwnSteps: false, routes: links, calls: [])
        #expect(layout.endpoints.map(\.role) == roles)
        #expect(layout.wires == roles.map(LinkedWire.input) + roles.map(LinkedWire.reply))
        #expect(layout.routes.sources["store"]?.map(\.caller) == (shared ? ["first", "second"] : ["first"]))
        #expect(layout.routes.sources["other"]?.map(\.caller) == (shared ? nil : ["second"]))
    }

    @Test func queueOwnershipSurvivesForwardingAndAHandlerSharesTheReplyFIFO() {
        let links = LinkedWire.Routes([
            .init(caller: "buyer", requirement: "desk", target: "counter", use: .awaited),
            .init(caller: "sender", requirement: "notice", target: "counter", use: .oneWay),
            .init(caller: "buyer", requirement: "ledger", target: "outer", use: .awaited)
        ])
        let layout = LinkedWire.Layout(members: ["counter"], handlers: ["counter"], hasOwnSteps: false,
                                       routes: links, calls: [])
        #expect(layout.endpoints.map(\.role) == ["counter"])
        #expect(layout.wires == [.output("counter"), .input("counter")])
        #expect(layout.routes.sources["outer"]?.map(\.caller) == ["buyer"])
        #expect(layout.endpoints.first?.answers == true)
    }
}
