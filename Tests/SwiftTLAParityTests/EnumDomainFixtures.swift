import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "IntEnumToggle")
struct IntEnumToggleModel {
    enum Mode: Int, CaseIterable, FiniteTLAValueDomain, StateExprConvertible {
        case idle = 0
        case active = 1

        static var defaultValue: Self { .idle }
        static let finiteValues = allCases
    }

    private(set) var mode: Mode = .idle

    @Process("algorithm", label: "Toggle") private static func run() async throws {
        while true { try await toggle() }
    }

    @TLAName("toggle") @Step private mutating func toggle() {
        mode = mode == .idle ? .active : .idle
    }

    @TLAName("TypeOK") @Invariant var definedMode: Bool { mode == .idle || mode == .active }
}

@TLAModel(named: "StringEnumToggle")
struct StringEnumToggleModel {
    enum Status: String, CaseIterable, FiniteTLAValueDomain, StateExprConvertible {
        case on = "e\u{301}", off, alias = "é"

        static var defaultValue: Self { .on }
        static let finiteValues: [Self] = [.on, .off]
    }

    private(set) var status: Status = .on

    @Process("algorithm", label: "Toggle") private static func run() async throws {
        while true { try await toggle() }
    }

    @TLAName("toggle") @Step private mutating func toggle() {
        status = status == .on ? .off : .on
    }

    @TLAName("TypeOK") @Invariant var definedStatus: Bool {
        (status == .on || status == .off) && (status.rawValue == "é" || status.rawValue == "off")
    }
}
