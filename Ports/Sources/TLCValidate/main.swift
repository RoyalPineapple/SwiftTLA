import PortRegistry
import SwiftTLAPortChecker

PortChecker.run(Array(CommandLine.arguments.dropFirst()), catalog: publishedPorts())
