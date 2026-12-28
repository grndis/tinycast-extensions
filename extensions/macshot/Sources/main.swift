import ExtensionKit
// Foundation has a Host too.
import class ExtensionKit.Host

let host = Host.standardIO()
await host.run { start in
    switch start.command {
    case "capture", "capture-fullscreen", "capture-last", "quick-capture", "ocr", "ocr-translate",
        "scroll-capture", "record", "record-fullscreen", "stop-recording", "history", "settings":
        MacshotURLCommand(action: start.command, start: start)
    case "open": OpenFilesCommand(start: start)
    case "open-from-clipboard": OpenFromClipboardCommand(start: start)
    case "copy-last-capture": CopyLastCaptureCommand(start: start)
    case "recent-captures": RecentCapturesCommand(start: start)
    default: nil
    }
}
