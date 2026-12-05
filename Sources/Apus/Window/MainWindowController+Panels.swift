import AppKit
import ApusCore

// Panels
extension MainWindowController {
    func showConsole(_ show: Bool) {
        guard console.isHidden == show else { return }
        if show {
            console.isHidden = false
            centerSplit.adjustSubviews()
            centerSplit.setPosition(centerSplit.bounds.height - lastConsoleHeight, ofDividerAt: 0)
        } else {
            lastConsoleHeight = max(120, console.frame.height)
            console.isHidden = true
            centerSplit.adjustSubviews()
        }
    }

    func showAgent(_ show: Bool) {
        if show {
            if agentPanel.isHidden || agentPanel.frame.width < 10 {
                agentPanel.isHidden = false
                mainSplit.adjustSubviews()
                mainSplit.setPosition(mainSplit.bounds.width - lastAgentWidth, ofDividerAt: 1)
            }
            agentPanel.focus()
        } else {
            lastAgentWidth = max(300, agentPanel.frame.width)
            agentPanel.isHidden = true
            mainSplit.adjustSubviews()
            window?.makeFirstResponder(editor.textView)
        }
    }

    @objc func toggleSidebar(_ sender: Any?) {
        guard workspace != nil else { return }
        if sidebar.isHidden || sidebar.frame.width < 10 {
            sidebar.isHidden = false
            mainSplit.adjustSubviews()
            mainSplit.setPosition(lastSidebarWidth, ofDividerAt: 0)
        } else {
            lastSidebarWidth = max(180, sidebar.frame.width)
            sidebar.isHidden = true
            mainSplit.adjustSubviews()
        }
    }

    @objc func toggleConsole(_ sender: Any?) { showConsole(console.isHidden) }

    @objc func toggleAgent(_ sender: Any?) {
        guard workspace != nil else { return }
        // エディタでテキストを選択したまま ⌘L を押したら、Cursor のようにその選択範囲をコンテキスト添付する
        let editorFocused = (window?.firstResponder as? NSView)?.isDescendant(of: editor) ?? false
        if editorFocused, let document = editor.document, editor.textView.selectedRange().length > 0 {
            askClaudeAboutSelection(document, editor.textView.selectedRange())
            return
        }
        let visible = !agentPanel.isHidden && agentPanel.frame.width > 10
        let focused = (window?.firstResponder as? NSView)?.isDescendant(of: agentPanel) ?? false
        if visible && !focused {
            agentPanel.focus()
        } else {
            showAgent(!visible)
        }
    }
}
