import Foundation

enum Paths {
    /// Python environment, model and settings. Override with YOMIKO_HOME.
    static let home: URL = {
        let files = FileManager.default
        let url = ProcessInfo.processInfo.environment["YOMIKO_HOME"].map { URL(fileURLWithPath: $0) }
            ?? files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Yomiko")
        // "make setup" creates it too, but people who only use Azure skip that step.
        try? files.createDirectory(at: url, withIntermediateDirectories: true)
        return url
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
