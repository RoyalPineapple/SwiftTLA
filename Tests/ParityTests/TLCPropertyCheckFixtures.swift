import Foundation
import UpstreamParity

struct TLCConditionalPropertyExecutor: TLCProcessExecuting {
  let unavailableBranch: Bool
  let violatedBranch: Bool

  func execute(_ request: TLCProcessRequest) throws -> TLCProcessResult {
    guard let directive = request.bundle.cfg.split(separator: "\n").first(where: { $0.hasPrefix("PROPERTY ") }) else {
      throw TLCProcessError.failedToStart("Expected a temporal property")
    }
    let selected = directive.dropFirst("PROPERTY ".count)
    if selected == "Conditional" {
      return .init(status: 255, stdout: "Unsupported temporal formula", stderr: "")
    }
    guard let definition = request.bundle.tla.split(separator: "\n").first(where: { $0.hasPrefix("\(selected) == ") }) else {
      throw TLCProcessError.failedToStart("Missing selected obligation")
    }
    if unavailableBranch, definition.contains(" == <>") {
      return .init(status: 255, stdout: "Unsupported obligation", stderr: "")
    }
    if violatedBranch, definition.contains(" == []") {
      try numberedInitialStateTrace().write(to: request.traceOutput)
      return .init(status: 12, stdout: "Error: Invariant is violated.", stderr: "")
    }
    return .init(status: 0, stdout: "Model checking completed. No error has been found.", stderr: "")
  }
}

struct TLCTautologyExecutor: TLCProcessExecuting {
  static let tautology = TLCProcessResult(status: 77,
    stdout: "Error: Temporal formula is a tautology (its negation is unsatisfiable).", stderr: "")
  let failingSafety: Bool

  func execute(_ request: TLCProcessRequest) throws -> TLCProcessResult {
    if request.invocation == .finiteGraph {
      try graphStream(case: request.finiteGraphCase, runID: request.runID).write(to: request.graphEvents)
    }
    if request.bundle.cfg.contains("PROPERTY Progress") { return Self.tautology }
    if failingSafety && request.bundle.cfg.contains("INVARIANT Positive") {
      try numberedInitialStateTrace().write(to: request.traceOutput)
      return .init(status: 12, stdout: "Error: Invariant Positive is violated.", stderr: "")
    }
    if request.bundle.cfg.contains("CHECK_DEADLOCK TRUE") {
      try numberedInitialStateTrace().write(to: request.traceOutput)
      return .init(status: 11, stdout: "Error: Deadlock reached.", stderr: "")
    }
    return .init(status: 0, stdout: "Model checking completed. No error has been found.", stderr: "")
  }
}

struct TLCUnsupportedPropertyExecutor: TLCProcessExecuting {
  let unsupportedProperty: Bool
  var partialBatchGraph = false
  var failure = TLCProcessResult(status: 255,
    stdout: "Error: Temporal formulas containing actions must be of forms <>[]A or []<>A.", stderr: "")

  func execute(_ request: TLCProcessRequest) throws -> TLCProcessResult {
    if request.invocation == .finiteGraph {
      try graphStream(case: request.finiteGraphCase, runID: request.runID).write(to: request.graphEvents)
    }
    let configuration = request.bundle.cfg
    if configuration.contains("PROPERTY Progress"),
       unsupportedProperty || configuration.contains("INVARIANT Positive") {
      if partialBatchGraph, request.invocation == .finiteGraph {
        try Data("{\"incomplete\":".utf8).write(to: request.graphEvents)
      }
      return failure
    }
    if configuration.contains("CHECK_DEADLOCK TRUE") {
      try numberedInitialStateTrace().write(to: request.traceOutput)
      return .init(status: 11, stdout: "Deadlock reached.", stderr: "")
    }
    return .init(status: 0, stdout: "Model checking completed. No error has been found.", stderr: "")
  }
}
