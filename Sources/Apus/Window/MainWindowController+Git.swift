import AppKit
import ApusCore

// Source control
extension MainWindowController {
    @objc func showSourceControl(_ sender: Any?) { presentSourceControl(selecting: nil) }

    /// 今のファイルの、HEAD（ステージ済みならステージ）からの差分を開く
    @objc func compareWithHead(_ sender: Any?) {
        guard let workspace, let document = editor.document else { return }
        if document.isDirty { saveDocument(nil) }
        let path = workspace.relativePath(document.url)
        guard workspace.git.files.contains(where: { $0.path == path }) else {
            statusBar.activity = L("{0} has no changes since HEAD", document.name)
            NSSound.beep()
            return
        }
        presentSourceControl(selecting: path)
    }

    @objc func gitPull(_ sender: Any?) { runGit(L("Pulling…")) { try $0.pull() } }

    @objc func gitPush(_ sender: Any?) {
        guard let workspace else { return }
        let branch = workspace.git.upstream == nil ? workspace.git.branch : nil
        runGit(L("Pushing…")) { try $0.push(setUpstream: branch) }
    }

    func presentSourceControl(selecting path: String?) {
        guard let workspace, let repository = workspace.repository else {
            NSSound.beep()
            return
        }
        sourceControl?.removeFromSuperview()
        let overlay = SourceControl(workspace: workspace, repository: repository)
        overlay.onOpen = { [weak self] path in self?.open(URL(fileURLWithPath: path)) }
        overlay.onDismiss = { [weak self] in
            self?.sourceControl = nil
            self?.window?.makeFirstResponder(self?.editor.textView)
        }
        if let path { overlay.select(path: path) }
        overlay.present(in: root)
        window?.makeFirstResponder(overlay)
        sourceControl = overlay
        workspace.refreshGit()
    }

    /// メニューから直接走らせる git の操作。結果はステータスバーに出す
    private func runGit(_ progress: String, _ work: @escaping @Sendable (GitRepository) throws -> Void) {
        guard let workspace, let repository = workspace.repository else { return }
        statusBar.activity = progress
        DispatchQueue.global(qos: .userInitiated).async {
            var failure: String?
            do { try work(repository) } catch { failure = error.localizedDescription }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.statusBar.activity = ""
                if let failure {
                    let alert = NSAlert()
                    alert.messageText = L("Git failed")
                    alert.informativeText = failure
                    if let window = self.window { alert.beginSheetModal(for: window) } else { alert.runModal() }
                }
                workspace.refreshGit()
            }
        }
    }
}
