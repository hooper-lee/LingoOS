import Foundation

/// Escaping helpers for the two-level problem:
/// Swift string -> JavaScript source -> AppleScript string literal.
enum ScriptEscape {

    /// Escape a value so it can be embedded inside an AppleScript double-quoted string literal.
    static func appleScript(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count + 16)
        for ch in s {
            switch ch {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default: out.append(ch)
            }
        }
        return out
    }

    /// Encode arbitrary text as base64 so that it can be handed to JavaScript without any
    /// quote/newline escaping headaches. Decoded on the JS side back into a UTF-8 string.
    static func base64Payload(_ s: String) -> String {
        Data(s.utf8).base64EncodedString()
    }

    /// JavaScript snippet that turns a base64 literal into a UTF-8 string.
    static let jsB64Decode = "function(b){return decodeURIComponent(Array.prototype.map.call(atob(b),function(c){return '%'+('00'+c.charCodeAt(0).toString(16)).slice(-2);}).join(''));}"
}
