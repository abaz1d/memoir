import os

/// Logger terpusat. Lihat lognya di Console.app (filter subsystem `local.memoir.app`)
/// atau: `log stream --predicate 'subsystem == "local.memoir.app"' --level debug`
enum Log {
    private static let subsystem = "local.memoir.app"
    static let capture = Logger(subsystem: subsystem, category: "capture")
    static let post = Logger(subsystem: subsystem, category: "postprocess")
    static let bridge = Logger(subsystem: subsystem, category: "bridge")
    static let transcript = Logger(subsystem: subsystem, category: "transcript")
    static let recovery = Logger(subsystem: subsystem, category: "recovery")
}
