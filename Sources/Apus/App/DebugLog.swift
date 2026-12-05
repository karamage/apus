import AppKit
import ApusCore

func debugLog(_ message: @autoclosure () -> String) {
    guard ProcessInfo.processInfo.environment["APUS_DEBUG"] != nil else { return }
    FileHandle.standardError.write(Data((message() + "\n").utf8))
}
