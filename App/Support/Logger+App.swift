import os

extension Logger {
    /// Category for the app shell (launch, windows, menus).
    static let app = Logger(subsystem: "app.dualpane", category: "app")
}
