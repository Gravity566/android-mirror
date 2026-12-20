import Foundation

struct ShellResult {
    let out: String
    let err: String
    let status: Int32
}

enum Tools {
    static let searchDirs = [
        "/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin",
        NSHomeDirectory() + "/Library/Android/sdk/platform-tools",
    ]
    static func find(_ name: String) -> String? {
        for d in searchDirs {
            let p = d + "/" + name
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }
    static var adb: String? { find("adb") }
    static var scrcpy: String? { find("scrcpy") }
    static var brew: String? { find("brew") }
}

func runProcess(_ exe: String, _ args: [String], env: [String: String] = [:], timeout: TimeInterval = 30) async -> ShellResult {
    await withCheckedContinuation { cont in
        DispatchQueue.global().async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: exe)
            p.arguments = args
            var e = ProcessInfo.processInfo.environment
            e["PATH"] = Tools.searchDirs.joined(separator: ":") + ":" + (e["PATH"] ?? "/usr/bin:/bin")
            for (k, v) in env { e[k] = v }
            p.environment = e
            let o = Pipe(), er = Pipe()
            p.standardOutput = o
            p.standardError = er
            do { try p.run() } catch {
                cont.resume(returning: ShellResult(out: "", err: "\(error)", status: -1))
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if p.isRunning { p.terminate() }
            }
            let box = DataBox()
            let g = DispatchGroup()
            g.enter()
            DispatchQueue.global().async {
                box.data = er.fileHandleForReading.readDataToEndOfFile()
                g.leave()
            }
            let outData = o.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            g.wait()
            cont.resume(returning: ShellResult(
                out: String(decoding: outData, as: UTF8.self),
                err: String(decoding: box.data, as: UTF8.self),
                status: p.terminationStatus))
        }
    }
}

final class DataBox { var data = Data() }

/// Quote a string for the Android device's shell.
func shq(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

struct ADB {
    var serial: String?
    func run(_ args: [String], timeout: TimeInterval = 30) async -> ShellResult {
        guard let adb = Tools.adb else { return ShellResult(out: "", err: "adb not installed", status: -1) }
        var a = args
        if let s = serial { a = ["-s", s] + a }
        return await runProcess(adb, a, timeout: timeout)
    }
    func shell(_ cmd: String, timeout: TimeInterval = 30) async -> ShellResult {
        await run(["shell", cmd], timeout: timeout)
    }
}

/// Parse `content query` output where `keys` is the projection order.
func parseRows(_ out: String, keys: [String]) -> [[String: String]] {
    let pattern = "^\\d+ " + keys.enumerated().map { i, k in
        i == keys.count - 1 ? "\(k)=(.*)" : "\(k)=(.*?), "
    }.joined() + "$"
    guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
    var rows: [[String: String]] = []
    for chunk in ("\n" + out).components(separatedBy: "\nRow: ").dropFirst() {
        let c = chunk.trimmingCharacters(in: .newlines)
        let ns = c as NSString
        guard let m = re.firstMatch(in: c, range: NSRange(location: 0, length: ns.length)) else { continue }
        var row: [String: String] = [:]
        for (i, k) in keys.enumerated() {
            let v = ns.substring(with: m.range(at: i + 1))
            row[k] = v == "NULL" ? "" : v
        }
        rows.append(row)
    }
    return rows
}
