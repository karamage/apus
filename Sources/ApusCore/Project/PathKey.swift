import Foundation

/// パスを比べられる形にそろえる。macOS の /tmp と /var は /private の下へのシンボリックリンクで、
/// standardizedFileURL は /private を外し、FSEvents は /private を付けたまま通知してくる
public enum PathKey {
    public static func of(_ path: String) -> String {
        var p = (path as NSString).standardizingPath
        for prefix in ["/private/tmp", "/private/var", "/private/etc"] where p == prefix || p.hasPrefix(prefix + "/") {
            p = String(p.dropFirst("/private".count))
        }
        return p
    }

    public static func of(_ url: URL) -> String { of(url.path) }
}
