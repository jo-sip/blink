import Foundation

/// Runs AppleScript off the main thread, one script at a time and in order. The app being scripted can take
/// seconds to answer, and waiting for it on the main thread would freeze the launcher.
enum AppleScript {
    private static let queue = DispatchQueue(label: "blink.applescript", qos: .userInitiated)

    /// `then` gets the error (number, message), or nil, on the main thread.
    static func run(_ work: @escaping () -> (Int, String)?, then: @escaping ((Int, String)?) -> Void) {
        queue.async {
            let failure = work()
            DispatchQueue.main.async { then(failure) }
        }
    }

    /// Waits its turn and for the answer; never call it from the main thread.
    static func wait<T>(_ work: () -> T) -> T { queue.sync(execute: work) }

    /// Blocks until done.
    static func execute(_ source: String) -> (Int, String)? {
        var err: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return (0, "The script couldn’t be read") }
        script.executeAndReturnError(&err)
        guard let err else { return nil }
        return (err[NSAppleScript.errorNumber] as? Int ?? 0, err[NSAppleScript.errorMessage] as? String ?? "")
    }
}
