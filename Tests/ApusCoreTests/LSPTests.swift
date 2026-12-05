import Foundation
import Testing
@testable import ApusCore

@Test func framerSplitsAcrossChunks() {
    var framer = JSONRPCFramer()
    let one = JSONRPCFramer.encode(["id": 1, "result": "ok"])
    let two = JSONRPCFramer.encode(["method": "x", "params": ["日本語": true]])
    var joined = one
    joined.append(two)
    let cut = one.count + 5
    let first = framer.append(joined.prefix(cut))
    #expect(first.count == 1)
    #expect(first[0]["result"]?.string == "ok")
    let second = framer.append(joined.suffix(from: cut))
    #expect(second.count == 1)
    #expect(second[0]["params"]?["日本語"]?.bool == true)
}

@Test func jsonDistinguishesBoolFromNumber() {
    let json = JSON.parse(#"{"a":true,"b":1,"c":1.5,"d":null,"e":[1,"x"]}"#)
    #expect(json?["a"] == .bool(true))
    #expect(json?["b"]?.int == 1)
    #expect(json?["c"]?.number == 1.5)
    #expect(json?["d"]?.isNull == true)
    #expect(json?["e"]?[1]?.string == "x")
}

@Test func snippetExpansion() {
    let expanded = Snippet.expand("append(${1:contentsOf: Sequence})")
    #expect(expanded.text == "append(contentsOf: Sequence)")
    #expect(expanded.cursor == 7)
    #expect(Snippet.expand("foo($0)").text == "foo()")
    #expect(Snippet.expand(#"price \$5"#).text == "price $5")
}
