@testable import CheckFixtures
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
@_spi(Checking) import SwiftTLA
import SwiftTLAModelPluginMacro
import Testing

/// `#check` writes the check and linked recovery calls at the test, copies its arguments into the children's code, and points
/// its issue at the line that names the model.
@Suite("The check macro writes the child processes at the test and returns the report")
struct CheckMacroExpansionTests {
    private func expand(_ source: String) throws -> String {
        let file = Parser.parse(source: source)
        try #require(!file.hasError)
        let context = BasicMacroExpansionContext(sourceFiles: [
            file: .init(moduleName: "Checks", fullFilePath: "/checks/Checks.swift")
        ])
        let node = try #require(file.statements.first?.item.as(MacroExpansionExprSyntax.self))
        return try CheckMacro.expansion(of: node, in: context).description
    }

    @Test("only linked discovery has a recovery call and no exit test repeats a crashing claim")
    func expansion() throws {
        let expanded = try expand("#check(TicketOffice.self)")
        let check = "await #expect(processExitsWith: .failure, observing: [\\.standardOutputContent, \\.standardErrorContent])"
        let launch = "await #expect(processExitsWith:"
        #expect(expanded.ranges(of: check).count == 2)
        #expect(expanded.contains("_runCheckInChild(recovering: true,"))
        #expect(expanded.ranges(of: launch).count == 3)
        #expect(expanded.ranges(of: "_replayDiscovery(").count == 1)
        #expect(expanded.contains("for: TicketOffice._checkerSubject)") && expanded.contains("._recordedInitial("))
        #expect(expanded.hasPrefix("SwiftTLATesting._checkReport({ () async throws(SwiftTLATesting.CheckReportUnavailable) -> SwiftTLATesting.CheckReport in"))
        #expect(expanded.contains("return try await SwiftTLATesting._checkModel("))
        let child = #"(named: "TicketOffice", claims: [], failing: [], fairness: nil, maximumStates: 1_000_000, "#
            + "{ try TicketOffice._checkerSubject.initialMachines() })"
        #expect(expanded.contains("SwiftTLATesting._runCheckInChild" + child))
        #expect(!expanded.contains("_runTracedCheckInChild"))
        #expect(expanded.contains(#"_checkModel(named: "TicketOffice", failing: [], maximumStates: 1_000_000, "#))
        #expect(expanded.contains("owner: TicketOffice.self, reduction: ._requireGate(TicketOffice._swiftTLAReduction)"))
        #expect(expanded.contains("#if os(macOS) || os(Linux)"))
        #expect(expanded.contains("return try SwiftTLATesting._recordUnsupportedModelCheck("))
        #expect(expanded.contains(#"fileID: "Checks/Checks.swift", filePath: "/checks/Checks.swift", line: 1, column: 1"#))
        #expect(!Parser.parse(source: "let _ = " + expanded).hasError)
    }

    /// The test's code before the first child: everything the test file runs, it runs in the test's own process.
    private func parentPart(_ expanded: String) throws -> Substring {
        let first = try #require(expanded.firstRange(of: "await #expect(processExitsWith:"))
        return expanded[..<first.lowerBound]
    }

    @Test("a configuration is built in the test's process and reaches every child as its formal values")
    func arguments() throws {
        let expanded = try expand("#check(DraftSave.self, configuration: .init(acknowledgeEveryEdit: false), maximumStates: 64)")
        // The author's expression appears once, before any child, in the test's own process.
        #expect(expanded.ranges(of: ".init(acknowledgeEveryEdit: false)").count == 1)
        #expect(try parentPart(expanded).contains(
            "SwiftTLATesting._configurationWire { try DraftSave._checkerSubject._configurationValue(.init(acknowledgeEveryEdit: false)) }"))
        let child = #"named: "DraftSave", claims: [], failing: [], fairness: nil, maximumStates: 64, "#
            + "{ try DraftSave._checkerSubject.initialMachines(configuration: DraftSave._checkerSubject._configuration(fromWire: "
        #expect(expanded.ranges(of: child).count == 2)
        #expect(expanded.contains("for: DraftSave._checkerSubject)") && expanded.contains("._recordedInitial("))
        #expect(expanded.ranges(of: "._configuration(fromWire: ").count == 3)
        #expect(!Parser.parse(source: "let _ = " + expanded).hasError)
    }

    @Test("a configuration and copies are built in the test's process and passed together to the children")
    func configurationAndCopies() throws {
        let expanded = try expand(#"#check(Street.self, configuration: .init(menu: [.reuben]), copies: [\.customers: 2])"#)
        #expect(expanded.ranges(of: ".init(menu: [.reuben])").count == 1)
        #expect(expanded.ranges(of: #"["customers": 2]"#).count == 1)
        let parent = try parentPart(expanded)
        #expect(parent.contains(".init(menu: [.reuben])") && parent.contains(#"["customers": 2]"#))
        #expect(expanded.ranges(of: "Street._checkerSubject.initialMachines(configuration: Street._checkerSubject._configuration(fromWire: ").count == 2)
        #expect(expanded.contains("for: Street._checkerSubject)") && expanded.contains("._recordedInitial("))
        #expect(!Parser.parse(source: "let _ = " + expanded).hasError)
    }

    @Test("without maximumStates: the expansion passes defaultCheckStateLimit")
    func defaultLimit() throws {
        let expanded = try expand("#check(TicketOffice.self)")
        let limit = try #require(expanded.firstMatch(of: /maximumStates: ([0-9_]+)/)?.1)
        #expect(Int(limit.filter { $0 != "_" }) == defaultCheckStateLimit)
    }

    @Test("claims are copied as their Swift names")
    func claims() throws {
        let expanded = try expand(
            #"#check(TicketOffice.self, claims: \.noDoubleSale, \.phone.paired, TicketOffice.respondsToEveryone)"#)
        let child = #"named: "TicketOffice", claims: ["noDoubleSale", "phone.paired", "respondsToEveryone"], "#
            + "failing: [], fairness: nil, maximumStates: 1_000_000, "
        #expect(expanded.ranges(of: child).count == 2)
        #expect(expanded.contains(#"_checkModel(named: "TicketOffice", failing: [], maximumStates: 1_000_000, "#))
    }

    @Test("a stopping: argument is rejected: whether a stop is a finding follows from the model")
    func rejectsStopping() {
        #expect { try expand("#check(TicketOffice.self, stopping: .allowed)") } throws: {
            String(describing: $0).hasPrefix("`#check` takes the model")
        }
    }

    @Test("a claim named by anything but a key path to a property or a method of the model is rejected")
    func rejectsOtherClaimForms() {
        #expect { try expand(#"#check(TicketOffice.self, claims: \.seats[0])"#) } throws: {
            String(describing: $0).hasPrefix("Name a claim by a key path")
        }
        #expect { try expand("#check(TicketOffice.self, claims: someClaim)") } throws: {
            String(describing: $0).hasPrefix("Name a claim as")
        }
    }

    @Test("a model named by a value instead of a type is rejected")
    func rejectsValue() {
        #expect { try expand("#check(model)") } throws: {
            String(describing: $0).hasPrefix("Name the model as")
        }
    }
}
