import Foundation

/// `Content-Length: N\r\n\r\n{...}` の形のメッセージを、届いたバイト列から切り出す
public struct JSONRPCFramer: Sendable {
    private var buffer = Data()

    public init() {}

    public mutating func append(_ data: Data) -> [JSON] {
        buffer.append(data)
        var messages: [JSON] = []
        let separator = Data("\r\n\r\n".utf8)
        while let headerEnd = buffer.range(of: separator) {
            let header = String(decoding: buffer[buffer.startIndex..<headerEnd.lowerBound], as: UTF8.self)
            var length: Int? = nil
            for line in header.split(separator: "\r\n") {
                let parts = line.split(separator: ":", maxSplits: 1)
                if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                    length = Int(parts[1].trimmingCharacters(in: .whitespaces))
                }
            }
            guard let length else {
                // 壊れたヘッダは捨てて次を探す
                buffer.removeSubrange(buffer.startIndex..<headerEnd.upperBound)
                continue
            }
            let bodyStart = headerEnd.upperBound
            guard buffer.distance(from: bodyStart, to: buffer.endIndex) >= length else { break }
            let bodyEnd = buffer.index(bodyStart, offsetBy: length)
            if let message = JSON.parse(Data(buffer[bodyStart..<bodyEnd])) { messages.append(message) }
            buffer.removeSubrange(buffer.startIndex..<bodyEnd)
        }
        // removeSubrange を重ねるとインデックスがずれていくので、詰め直す
        buffer = Data(buffer)
        return messages
    }

    public static func encode(_ message: JSON) -> Data {
        let body = message.serialized()
        var data = Data("Content-Length: \(body.count)\r\n\r\n".utf8)
        data.append(body)
        return data
    }
}
