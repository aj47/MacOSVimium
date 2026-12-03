import AppKit

if Dump.tree(CommandLine.arguments) { exit(0) }
if Dump.run(CommandLine.arguments) { exit(0) }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
