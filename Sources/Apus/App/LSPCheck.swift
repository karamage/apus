import Foundation
import ApusCore

enum LSPCheck {
    /// definitionAt に "行:列"（1 始まり）を渡すと、その位置の定義元も表示する
    static func run(root: String, file: String, definitionAt: String? = nil) -> Never {
        Environment.resolveLoginPath()
        let rootURL = URL(fileURLWithPath: root).standardizedFileURL
        let fileURL = rootURL.appendingPathComponent(file)
        guard let client = LSPClient(root: rootURL) else {
            print("sourcekit-lsp not found")
            exit(1)
        }
        let done = DispatchSemaphore(value: 0)
        client.onDiagnostics = { url, diagnostics in
            print("diagnostics for \(url.lastPathComponent): \(diagnostics.count)")
            for d in diagnostics { print("  \(d.range.start.line + 1):\(d.range.start.character + 1) \(d.severity) \(d.message)") }
        }
        Task {
            let ok = await client.start()
            print("initialize: \(ok)")
            let text = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
            client.didOpen(fileURL, text: text)
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            let lines = text.components(separatedBy: "\n")
            if let index = lines.firstIndex(where: { $0.contains("tasks.") }) {
                let column = (lines[index] as NSString).range(of: "tasks.").location + 6
                let items = await client.completion(fileURL, at: LSPPosition(line: index, character: column))
                print("completion at \(index + 1):\(column + 1): \(items.count) items, e.g. \(items.prefix(5).map(\.label))")
            }
            if let spec = definitionAt?.split(separator: ":").compactMap({ Int($0) }), spec.count == 2 {
                let position = LSPPosition(line: spec[0] - 1, character: spec[1] - 1)
                if let location = await client.definition(fileURL, at: position) {
                    print("definition at \(spec[0]):\(spec[1]): \(location.uri.path):\(location.range.start.line + 1):\(location.range.start.character + 1)")
                } else {
                    print("definition at \(spec[0]):\(spec[1]): none")
                }
            }
            client.shutdown()
            done.signal()
        }
        done.wait()
        exit(0)
    }
}
