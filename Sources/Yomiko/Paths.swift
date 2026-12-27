import Foundation

enum Paths {
    /// Python environment, model and settings. Override with YOMIKO_HOME.
    static let home: URL = {
        if let p = ProcessInfo.processInfo.environment["YOMIKO_HOME"] { return URL(fileURLWithPath: p) }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Yomiko")
    }()
    static let settings = home.appendingPathComponent("settings.json")
    static let usage = home.appendingPathComponent("usage.json")
    static let azureVoices = home.appendingPathComponent("azure-voices.json")
    static let python = home.appendingPathComponent("venv/bin/python")
    static let modelSnapshots = home
        .appendingPathComponent("huggingface/hub/models--hexgrad--Kokoro-82M/snapshots")
    static let supervisor = Bundle.main.resourceURL!.appendingPathComponent("backend/supervisor.py")
    static let log = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Logs/Yomiko.log")

    static var isBackendInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: python.path)
            && FileManager.default.fileExists(atPath: modelSnapshots.path)
    }
}
