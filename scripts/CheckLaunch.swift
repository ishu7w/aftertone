import AppKit

let path = URL(fileURLWithPath: CommandLine.arguments[1])
let domain = CommandLine.arguments[2]
precondition(domain.hasPrefix("local.aftertone.test."))
let config = NSWorkspace.OpenConfiguration()
config.createsNewApplicationInstance = true
config.activates = false
config.arguments = ["-islandEnabled", "NO", "-headphonesEnabled", "NO"]
let app: NSRunningApplication = try await NSWorkspace.shared.openApplication(at: path, configuration: config)
precondition(app.bundleIdentifier == domain && app.bundleURL?.standardizedFileURL.path == path.path)
for _ in 0..<100 {
    if app.isFinishedLaunching || app.isTerminated { break }
    try await Task.sleep(for: .milliseconds(100))
}
try await Task.sleep(for: .seconds(2))
let ready = app.isFinishedLaunching && !app.isTerminated
guard app.terminate() else { fatalError("Test app quit request failed") }
for _ in 0..<100 {
    if app.isTerminated { break }
    try await Task.sleep(for: .milliseconds(100))
}
precondition(ready && app.isTerminated, "Launch or graceful termination failed")
