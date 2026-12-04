import os

/// Debug output, free unless someone is reading it:
/// log stream --level debug --predicate 'subsystem == "app.openswissknife"'
enum Log {
    static let app = Logger(subsystem: "app.openswissknife", category: "app")
    static let clipboard = Logger(subsystem: "app.openswissknife", category: "clipboard")
    static let calendar = Logger(subsystem: "app.openswissknife", category: "calendar")
    static let notch = Logger(subsystem: "app.openswissknife", category: "notch")
    static let field = Logger(subsystem: "app.openswissknife", category: "field")
}
