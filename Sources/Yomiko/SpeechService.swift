import Foundation

/// Runs the Python backend and exchanges one JSON object per line with it.
final class SpeechService {
    private var proc: Process?
    private var input: FileHandle?
    private var buffer = Data()
    var onMessage: (([String: Any]) -> Void)?
    var onExit: (() -> Void)?

    func start() throws {
        let p = Process(), stdin = Pipe(), stdout = Pipe()
        p.executableURL = Paths.python
        p.arguments = [Paths.supervisor.path]
        // Never write __pycache__ into the signed app bundle.
        p.environment = ProcessInfo.processInfo.environment.merging(
            ["YOMIKO_HOME": Paths.home.path, "PYTHONDONTWRITEBYTECODE": "1"]) { $1 }
        p.standardInput = stdin
        p.standardOutput = stdout
        FileManager.default.createFile(atPath: Paths.log.path, contents: nil)
        p.standardError = try FileHandle(forWritingTo: Paths.log)
        buffer = Data()
        stdout.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.receive(d) }
        }
        p.terminationHandler = { [weak self] ended in
            DispatchQueue.main.async {
                guard let self, self.proc === ended else { return }  // replaced or shut down on purpose
                self.proc = nil
                self.input = nil
                self.onExit?()
            }
        }
        try p.run()
        proc = p
        input = stdin.fileHandleForWriting
    }

    private func receive(_ d: Data) {
        buffer.append(d)
        while let nl = buffer.firstIndex(of: 10) {
            let line = Data(buffer[buffer.startIndex..<nl])
            buffer = Data(buffer[buffer.index(after: nl)...])
            if let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { onMessage?(o) }
        }
    }

    func send(_ msg: [String: Any]) {
        guard var d = try? JSONSerialization.data(withJSONObject: msg) else { return }
        d.append(10)
        let h = input
        DispatchQueue.global().async { try? h?.write(contentsOf: d) }
    }

    /// Closing stdin tells the backend to stop and exit; it is killed if it has not done so in 1.5 s.
    func shutdown() {
        try? input?.close()
        input = nil
        guard let p = proc else { return }
        proc = nil
        let end = Date().addingTimeInterval(1.5)
        while p.isRunning && Date() < end { usleep(20_000) }
        if p.isRunning { kill(p.processIdentifier, SIGKILL) }
    }
}
