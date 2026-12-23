import Foundation
import SwiftTLA

func projectURL(_ path: String) -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent(path)
        .standardizedFileURL
}

/// Whether `error` is a refused step, whatever its reason: for a test that walks many actions, each refused for a
/// reason of its own. A test of one refusal names its reason.
func isRefusal(_ error: any Error) -> Bool {
    guard case .noMatchingSuccessor = error as? GeneratedMachineError else { return false }
    return true
}
