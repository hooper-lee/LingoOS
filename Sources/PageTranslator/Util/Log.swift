import Foundation
import os.log

enum Log {
    private static let logger = Logger(subsystem: "com.hooper.LingoOS", category: "app")

    static func info(_ msg: String) { logger.info("\(msg, privacy: .public)") }
    static func warn(_ msg: String) { logger.warning("\(msg, privacy: .public)") }
    static func error(_ msg: String) { logger.error("\(msg, privacy: .public)") }

    /// Optional console mirroring when launched with `PAGE_TRANSLATOR_DEBUG=1`.
    private static var mirror: Bool = ProcessInfo.processInfo.environment["PAGE_TRANSLATOR_DEBUG"] == "1"

    static func debug(_ msg: String) {
        logger.debug("\(msg, privacy: .public)")
        if mirror { FileHandle.standardError.write(("[PT] " + msg + "\n").data(using: .utf8)!) }
    }
}
