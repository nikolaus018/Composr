import ComposrAssist
import Foundation

// Connects an AI assistant to Composr over the Model Context Protocol (stdin and stdout).
// It starts with the assistant, so it stays tiny and only opens Composr, behind everything else, when a tool is really used.
setvbuf(stdout, nil, _IOLBF, 0)
signal(SIGPIPE, SIG_IGN)

func openComposr() {
    let me = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let app = (Bundle.main.executableURL ?? me).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = ["-g"] + (app.pathExtension == "app" ? [app.path] : ["-b", "win.ringtwo.composr"])
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    try? p.run()
    p.waitUntilExit()
}
let mcp = MCP(inside: ProcessInfo.processInfo.environment["COMPOSR_INSIDE"] != nil) { tool, args, client in
    await withCheckedContinuation { c in
        DispatchQueue.global().async {
            if let r = Wire.ask(tool, args, client: client) {
                c.resume(returning: r)
                return
            }
            // A test copy is started by its test, never from here.
            if ProcessInfo.processInfo.environment["COMPOSR_SOCKET"] == nil {
                openComposr()
                for _ in 0..<80 {
                    Thread.sleep(forTimeInterval: 0.25)
                    if let r = Wire.ask(tool, args, client: client) {
                        c.resume(returning: r)
                        return
                    }
                }
            }
            c.resume(
                returning: Reply(
                    "Composr isn't answering. Open it, and check that \"Let AI Assistants Help\" is on in Composr › Settings › AI.",
                    failed: true))
        }
    }
}
let out = NSLock()
let all = DispatchGroup()
/// An assistant that quit in the middle of a request doesn't read any more. Then there's nobody left to work for.
func say(_ d: Data) { out.withLock { do { try FileHandle.standardOutput.write(contentsOf: d + [10]) } catch { exit(0) } } }
var tools: Task<Void, Never>?
while let l = readLine(strippingNewline: true) {
    if l.allSatisfy(\.isWhitespace) { continue }
    let d = Data(l.utf8)
    let before = tools
    all.enter()
    // Tool calls happen in the order they were made. Everything else is answered at once.
    let isTool = JSON.parse(d)?["method"].text == "tools/call"
    let t = Task.detached {
        if isTool { await before?.value }
        if let r = await mcp.handle(d) { say(r) }
        all.leave()
    }
    if isTool { tools = t }
}
all.wait()
