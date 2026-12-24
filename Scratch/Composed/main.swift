import Foundation

if ProcessInfo.processInfo.environment["SELF"] != nil {
    try SelfCheck.run()
} else {
    try ComposedFirstRun.run()
}
