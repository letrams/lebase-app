import Foundation
import ZvodCore

/// Процес помічника входу в Telegram (Support/telegram-login.py, Telethon): команди — JSON-рядками в stdin,
/// події — з stdout на головну чергу (FIFO, порядок важливий: «done» перед «dialogs»).
/// Рядків stdout не логуємо: у «done» — рядок сесії. stderr — лише останній рядок, коли процес упав.
@MainActor
final class TelegramHelperProcess {
    private var proc: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var errTail = ""
    private var sawError = false
    var onEvent: (TelegramEvent) -> Void = { _ in }

    var isRunning: Bool { proc?.isRunning ?? false }

    static var script: String? { Bundle.main.url(forResource: "telegram-login", withExtension: "py")?.path }

    static func tool(_ name: String) -> String? {
        TelegramTools.locate(name, home: NSHomeDirectory()) { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Запустити з api_id / api_hash; помилка — одразу як подія.
    func start(_ creds: TelegramCredentials) {
        stop()
        guard let script = Self.script else { onEvent(.error(.init(code: "HELPER_EXIT", message: "немає telegram-login.py у бандлі"))); return }
        guard let args = TelegramTools.helperArgs(uv: Self.tool("uv"), python: Self.tool("python3"), script: script) else {
            onEvent(.error(.init(code: "NO_PYTHON"))); return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: args[0])
        p.arguments = Array(args.dropFirst())
        p.currentDirectoryURL = FileManager.default.temporaryDirectory
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = TelegramTools.dirs(home: NSHomeDirectory()).joined(separator: ":") + ":" + (env["PATH"] ?? "")
        env["TELEGRAM_API_ID"] = creds.apiId
        env["TELEGRAM_API_HASH"] = creds.apiHash
        env["PYTHONUNBUFFERED"] = "1"
        p.environment = env
        let out = Pipe(), err = Pipe(), inp = Pipe()
        p.standardOutput = out; p.standardError = err; p.standardInput = inp
        Shell.noSigPipe(inp)
        buffer = Data(); errTail = ""; sawError = false
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            DispatchQueue.main.async { self?.consume(d) }
        }
        err.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty else { return }
            let last = String(decoding: d, as: UTF8.self).split(separator: "\n").last.map(String.init) ?? ""
            DispatchQueue.main.async { if !last.isEmpty { self?.errTail = String(last.prefix(200)) } }
        }
        p.terminationHandler = { [weak self] pr in
            let status = pr.terminationStatus
            DispatchQueue.main.async {
                guard let self, self.proc === pr else { return }
                out.fileHandleForReading.readabilityHandler = nil
                err.fileHandleForReading.readabilityHandler = nil
                self.proc = nil; self.input = nil
                if status != 0 && !self.sawError { self.onEvent(.error(.init(code: "HELPER_EXIT", message: self.errTail.isEmpty ? nil : self.errTail))) }
            }
        }
        do {
            try p.run()
            proc = p; input = inp.fileHandleForWriting
        } catch {
            onEvent(.error(.init(code: "HELPER_EXIT", message: error.localizedDescription)))
        }
    }

    func send(_ c: TelegramCommand) {
        guard let input else { return }
        try? input.write(contentsOf: Data((c.line + "\n").utf8))
    }

    func stop() {
        guard let p = proc else { return }
        send(.quit)
        try? input?.close()
        proc = nil; input = nil
        let pr = p
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if pr.isRunning { pr.terminate() } }
    }

    private func consume(_ d: Data) {
        guard !d.isEmpty else { return }
        buffer.append(d)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...nl)
            guard let e = TelegramEvent.parse(line) else { continue }
            if case .error = e { sawError = true }
            onEvent(e)
        }
    }
}
