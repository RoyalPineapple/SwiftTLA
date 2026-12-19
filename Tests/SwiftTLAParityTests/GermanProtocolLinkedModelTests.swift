import PortTestScope
import PortRegistry
import SwiftTLA
import Testing
import UpstreamParity
import UpstreamPorts

@Suite(PublishedPortsScope())
struct GermanProtocolLinkedModelTests {
    @Test("linked struct ports export their authored module names and refinements")
    func linkedModuleNames() throws {
        let mutex = try renderCorpusValidation(GermanCMPWithMutexChecks.mcGermanCMPWithMutex.request)
        let control = try renderCorpusValidation(APGermanControlChecks.mcGermanControl.request)
        let data = try renderCorpusValidation(APGermanDataChecks.mcGermanData.request)
        #expect(mutex.tlaBundle.root.name == "GermanCMPWithMutex")
        #expect(control.tlaBundle.root.name == "GermanControl")
        #expect(data.tlaBundle.root.name == "GermanData")
        #expect(control.tlaBundle.imports.contains { $0.name == "GermanCMPWithMutex" })
        #expect(data.tlaBundle.imports.contains { $0.name == "GermanControl" })
        #expect(control.checkNames.contains("Refinement"))
        #expect(data.checkNames.contains("Refinement"))
    }

    @Test("native linked ports preserve model values, request choices and correlated data starts")
    func linkedNativeValues() throws {
        let starts = try APGermanDataChecks.mcGermanData.request.initialMachines()
        #expect(starts.count == 2)
        #expect(Set(starts.map { $0.state.memoryData }) == [.d1, .d2])
        #expect(starts.allSatisfy { $0.state.latestData == $0.state.memoryData })
        let start = try #require(starts.first)
        #expect(start.state.requester == .noNode)
        #expect(try Set(start.enabledActions()) == [.sendRequest(node: .n1), .sendRequest(node: .n2)])
        let outgoing = try start.successors().filter { $0.action == .sendRequest(node: .n1) }
        #expect(outgoing.count == 2)
        #expect(outgoing.contains { $0.machine.state.requestChannel[.n1]?.cmd == .requestShared })
        #expect(outgoing.contains { $0.machine.state.requestChannel[.n1]?.cmd == .requestExclusive })
    }
}
