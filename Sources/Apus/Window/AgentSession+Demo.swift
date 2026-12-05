import AppKit
import ApusCore

extension AgentSession {
    func injectDemoChanges(_ changes: [ProjectSnapshot.Change]) {
        setDemoChanges(changes)
    }
}
