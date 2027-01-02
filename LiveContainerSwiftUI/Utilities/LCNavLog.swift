//
//  LCNavLog.swift
//  LiveContainerSwiftUI
//
//  NSLog-shaped diagnostic logging that also lands in Documents/LCNav.log
//  (see LCSharedUtils), readable and copyable from Settings > Advanced
//  after a device test. Format and arguments are exactly NSLog's, so the
//

import Foundation

func LCNavLog(_ format: String, _ arguments: CVarArg...) {
    guard LCSharedUtils.diagnosticLogEnabled() else { return }
    LCSharedUtils.appendNavLogLine(String(format: format, arguments: arguments))
}

/// Unified operation log (build #31, temporary whole):
/// one line per user-visible operation -- open, close,
/// minimize, switch, edge swipe, cover, adoption, hold,
/// portal, recognizer, lights, mode -- so a device log
/// reads as the sequence of things that happened, with
/// the accumulation counters beside each. Single entry,
/// gated on the same diagnostic switch, detail built
/// only when the switch is on (autoclosure). Deleted
/// whole with every call site and counter once the
/// fluency fixes are device-confirmed; see
/// REGRESSION-DISCIPLINE.md.
enum LCOpCounters {
    /// Portal mirrors created this process (entrance
    /// portal removed in build #31; card portals remain).
    static var portalsCreated = 0
}

func LCOpLog(_ op: String, _ detail: @autoclosure () -> String = "") {
    guard LCSharedUtils.diagnosticLogEnabled() else { return }
    LCSharedUtils.appendNavLogLine(
        "[LCOp] \(op) \(detail()) covers=\(LCZoomSnapshotViewController.liveCoverCount) portals=\(LCOpCounters.portalsCreated)")
}
