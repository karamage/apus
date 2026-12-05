import Foundation

/// Xcode プロジェクトの補助情報。xcodebuild は Xcode.app があるときだけ動く
public enum XcodeProject {
    /// `xcodebuild -list -json` の出力から最初のスキームを選ぶ
    public static func firstScheme(fromListJSON text: String) -> String? {
        guard let json = JSON.parse(text) else { return nil }
        let schemes = json["project"]?["schemes"]?.array ?? json["workspace"]?["schemes"]?.array ?? []
        return schemes.compactMap(\.string).first
    }

    /// pbxproj に iOS の SDK 指定があるか。ビルド設定を全部読むより桁違いに速い
    public static func targetsIOS(_ container: URL) -> Bool {
        pbxprojText(container)?.contains("SDKROOT = iphoneos") ?? false
    }

    /// project.pbxproj の中身。ワークスペースなら隣の .xcodeproj を読む
    public static func pbxprojText(_ container: URL) -> String? {
        var project = container
        if container.pathExtension == "xcworkspace" {
            let parent = container.deletingLastPathComponent()
            let entries = (try? FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)) ?? []
            guard let found = entries.first(where: { $0.pathExtension == "xcodeproj" }) else { return nil }
            project = found
        }
        return try? String(contentsOf: project.appendingPathComponent("project.pbxproj"), encoding: .utf8)
    }

    /// pbxproj の IPHONEOS_DEPLOYMENT_TARGET のうち一番低いもの
    public static func iosDeploymentTarget(pbxproj text: String) -> String? {
        let pattern = #"IPHONEOS_DEPLOYMENT_TARGET = "?([0-9.]+)"?;"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        let versions = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 1)) }
        return versions.min { $0.compare($1, options: .numeric) == .orderedAscending }
    }

    /// Xcode プロジェクトのビルド設定は sourcekit-lsp からは見えない。
    /// ファイル単体で解析すると @main がスクリプト扱いでエラーになり、他のファイルの型も見えないので、
    /// ライブラリとして、アプリのソース一式と、iOS なら iOS シミュレータの SDK で解析させる
    public static func fallbackSwiftFlags(sources: [String], iosSDK: String?, deploymentTarget: String?, arch: String) -> [String] {
        var flags = ["-parse-as-library"]
        if let iosSDK {
            flags += ["-sdk", iosSDK, "-target", "\(arch)-apple-ios\(deploymentTarget ?? "17.0")-simulator"]
        }
        // テストのファイルは XCTest を読み込むので、アプリ本体の解析には混ぜない
        return flags + sources.filter { !$0.contains("Tests/") && !$0.contains("Tests.swift") }
    }

    /// iOS シミュレータでビルドして起動するシェルスクリプト。手順を 1 本の出力として見せるため、まとめて /bin/sh に渡す
    public static func simulatorRunScript(container: URL, scheme: String) -> String {
        let flag = container.pathExtension == "xcworkspace" ? "-workspace" : "-project"
        let dd = ".build/apus-derived"
        return """
            set -e
            UDID=$(xcrun simctl list devices booted | grep -Eo '[0-9A-F-]{36}' | head -1)
            if [ -z "$UDID" ]; then
              UDID=$(xcrun simctl list devices available | grep -E 'iPhone' | grep -Eo '[0-9A-F-]{36}' | head -1)
              echo "Booting simulator $UDID"
              xcrun simctl boot "$UDID" || true
            fi
            open -a Simulator
            xcodebuild \(flag) \(shellQuote(container.lastPathComponent)) -scheme \(shellQuote(scheme)) -destination "id=$UDID" -derivedDataPath \(dd) build
            APP=$(find \(dd)/Build/Products -maxdepth 2 -name '*.app' -path '*iphonesimulator*' | head -1)
            BUNDLE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist")
            echo "Installing $BUNDLE"
            xcrun simctl install "$UDID" "$APP"
            xcrun simctl launch --console-pty "$UDID" "$BUNDLE"
            """
    }

    /// `xcrun simctl list devices available -j` の出力から、起動中のもの、なければ最初の iPhone を選ぶ
    public static func preferredSimulator(fromListJSON text: String) -> String? {
        guard let runtimes = JSON.parse(text)?["devices"]?.object else { return nil }
        // 新しいランタイムを先に見る
        let devices = runtimes.keys.sorted(by: >).flatMap { runtimes[$0]?.array ?? [] }
        func udid(_ device: JSON) -> String? { device["udid"]?.string }
        if let booted = devices.first(where: { $0["state"]?.string == "Booted" }) { return udid(booted) }
        return devices.first(where: { ($0["name"]?.string ?? "").hasPrefix("iPhone") }).flatMap(udid)
    }

    public static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
