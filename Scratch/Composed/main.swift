import Foundation

if ProcessInfo.processInfo.environment["SELFCHECK"] != nil {
    try CheckerSelfCheckRun.run()
} else if ProcessInfo.processInfo.environment["SELF"] != nil {
    try SelfCheck.run()
} else if let directory = RandomFairRun.directory {
    try RandomFairRun.run(directory)
} else if FairnessRun.on {
    try FairnessRun.run()
} else if ProcessInfo.processInfo.environment["SPREAD"] != nil {
    try Spread.run()
} else {
    var strict: StrictTally? = ProcessInfo.processInfo.environment["STRICT"] == nil ? nil : StrictTally()
    if strict != nil { try PlantedCases.run(&strict!) }
    try ComposedFirstRun.run(strict: &strict)
    if let strict { print(strict.summary) }
    if Reports.on { print(Reports.tally.summary()) }
    if StructSide.on { print(StructSide.summary) }
}
