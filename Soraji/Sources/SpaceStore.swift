import Foundation
import AppKit

@Observable
class SpaceStore {
    var spaces: [SpaceInfo] = []
    var activeJobs: [String: TranscriptionJob] = [:]

    private let dataDir: URL
    private let pythonPath: String
    private let scriptPath: String

    init() {
        let root = SpaceStore.findRepoRoot()
        self.dataDir = root.appendingPathComponent("space-subtitler/data")
        self.pythonPath = root.appendingPathComponent("space-subtitler/.venv/bin/python").path
        self.scriptPath = root.appendingPathComponent("space-subtitler/process.py").path
        let log = "[Soraji] root=\(root.path) python=\(FileManager.default.fileExists(atPath: pythonPath)) script=\(FileManager.default.fileExists(atPath: scriptPath))\n"
        try? log.write(toFile: "/tmp/soraji_debug.txt", atomically: true, encoding: .utf8)
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        loadSpaces()
    }

    static func findRepoRoot() -> URL {
        // Check relative to the app bundle (works for Soraji.app inside the repo)
        var dir = Bundle.main.bundleURL
        for _ in 0..<5 {
            if FileManager.default.fileExists(atPath: dir.appendingPathComponent("space-subtitler").path) {
                return dir
            }
            dir = dir.deletingLastPathComponent()
        }
        // Check relative to CWD
        dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        for _ in 0..<5 {
            if FileManager.default.fileExists(atPath: dir.appendingPathComponent("space-subtitler").path) {
                return dir
            }
            dir = dir.deletingLastPathComponent()
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    }

    // MARK: - Data access

    func loadSpaces() {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(
            at: dataDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: .skipsHiddenFiles
        ) else {
            spaces = []
            return
        }

        spaces = dirs
            .filter { $0.hasDirectoryPath }
            .compactMap { dir -> SpaceInfo? in
                let url = dir.appendingPathComponent("transcript.json")
                guard let data = try? Data(contentsOf: url),
                      let t = try? JSONDecoder().decode(Transcript.self, from: data) else { return nil }
                let hasZH = t.segments.contains { $0.zh != nil && !($0.zh?.isEmpty ?? true) }
                return SpaceInfo(
                    id: dir.lastPathComponent,
                    title: t.metadata.title,
                    duration: t.metadata.duration,
                    hasTranslation: hasZH,
                    processedAt: t.metadata.processedAt,
                    segmentCount: t.segments.count
                )
            }
            .sorted { $0.processedAt > $1.processedAt }
    }

    func loadTranscript(spaceId: String) -> Transcript? {
        let url = dataDir.appendingPathComponent(spaceId).appendingPathComponent("transcript.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Transcript.self, from: data)
    }

    func findAudio(spaceId: String) -> URL? {
        let dir = dataDir.appendingPathComponent(spaceId)
        for ext in ["mp3", "m4a", "wav", "ogg"] {
            let url = dir.appendingPathComponent("audio.\(ext)")
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        // Fallback: any audio file in the directory
        if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            return files.first { ["mp3", "m4a", "wav", "ogg"].contains($0.pathExtension) }
        }
        return nil
    }

    func deleteSpace(spaceId: String) {
        try? FileManager.default.removeItem(at: dataDir.appendingPathComponent(spaceId))
        activeJobs.removeValue(forKey: spaceId)
        loadSpaces()
    }

    // MARK: - Translation

    func translationPrompt(spaceId: String) -> String? {
        guard let t = loadTranscript(spaceId: spaceId) else { return nil }
        var lines = [
            "Translate each of the following Japanese subtitle segments into Simplified Chinese.\n",
            "Rules:",
            "- Return ONLY a valid JSON object: {\"translations\": {\"<id>\": \"<chinese>\", ...}}",
            "- Use the EXACT segment IDs shown in brackets",
            "- Do not merge, split, or reorder segments",
            "- Preserve the meaning of conversational/informal speech naturally\n",
            "Segments:\n",
        ]
        for seg in t.segments where !seg.text.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.append("[\(seg.id)] \(seg.text)")
        }
        return lines.joined(separator: "\n")
    }

    func mergeTranslations(spaceId: String, translations: [String: String]) -> Int {
        let url = dataDir.appendingPathComponent(spaceId).appendingPathComponent("transcript.json")
        guard let data = try? Data(contentsOf: url),
              var t = try? JSONDecoder().decode(Transcript.self, from: data) else { return 0 }

        var count = 0
        for i in t.segments.indices {
            if let zh = translations[String(t.segments[i].id)] {
                t.segments[i].zh = zh
                count += 1
            }
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        if let encoded = try? encoder.encode(t) {
            try? encoded.write(to: url)
        }
        loadSpaces()
        return count
    }

    // MARK: - Processing (Python bridge)

    func startProcessing(source: String, title: String? = nil) -> String {
        let spaceId: String
        if let range = source.range(of: #"spaces/([A-Za-z0-9_]+)"#, options: .regularExpression),
           let capRange = source.range(of: #"[A-Za-z0-9_]+"#, options: .regularExpression, range: source.index(range.lowerBound, offsetBy: 7)..<range.upperBound) {
            spaceId = String(source[capRange])
        } else if source.hasPrefix("http") || source.hasPrefix("x.com") || source.hasPrefix("twitter.com") {
            spaceId = String(source.suffix(12).filter { $0.isLetter || $0.isNumber })
        } else {
            let name = URL(fileURLWithPath: source).deletingPathExtension().lastPathComponent
            spaceId = name.replacingOccurrences(of: "[^\\w\\-.]", with: "_", options: .regularExpression)
        }

        activeJobs[spaceId] = TranscriptionJob(id: spaceId, status: .downloading, startedAt: Date(), title: title)

        DispatchQueue.global(qos: .userInitiated).async { [self] in
            runPythonProcess(spaceId: spaceId, source: source, title: title)
        }

        return spaceId
    }

    private func runPythonProcess(spaceId: String, source: String, title: String?) {
        // Verify paths exist
        guard FileManager.default.fileExists(atPath: pythonPath) else {
            DispatchQueue.main.async {
                self.activeJobs[spaceId]?.status = .error("Python not found at \(self.pythonPath)")
            }
            return
        }
        guard FileManager.default.fileExists(atPath: scriptPath) else {
            DispatchQueue.main.async {
                self.activeJobs[spaceId]?.status = .error("process.py not found at \(self.scriptPath)")
            }
            return
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pythonPath)

        var args = [scriptPath, "process", source, "--space-id", spaceId]
        if let t = title { args += ["-t", t] }
        proc.arguments = args

        // Ensure PATH includes homebrew + venv so yt-dlp/ffmpeg are found when launched from Finder
        let venvBin = URL(fileURLWithPath: pythonPath).deletingLastPathComponent().path
        var env = ProcessInfo.processInfo.environment
        let extraPaths = [venvBin, "/opt/homebrew/bin", "/usr/local/bin"]
        env["PATH"] = (extraPaths + [env["PATH"] ?? ""]).joined(separator: ":")
        proc.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do { try proc.run() } catch {
            DispatchQueue.main.async {
                self.activeJobs[spaceId]?.status = .error("Failed to launch: \(error.localizedDescription)")
            }
            return
        }

        let handle = outPipe.fileHandleForReading
        var buffer = ""

        while true {
            let data = handle.availableData
            if data.isEmpty { break }
            guard let chunk = String(data: data, encoding: .utf8) else { continue }
            buffer += chunk

            while let newline = buffer.firstIndex(of: "\n") {
                let line = String(buffer[buffer.startIndex..<newline]).trimmingCharacters(in: .whitespacesAndNewlines)
                buffer = String(buffer[buffer.index(after: newline)...])
                guard !line.isEmpty else { continue }

                DispatchQueue.main.async {
                    if line.hasPrefix("STATUS:") {
                        switch String(line.dropFirst(7)) {
                        case "downloading": self.activeJobs[spaceId]?.status = .downloading
                        case "transcribing": self.activeJobs[spaceId]?.status = .transcribing
                        case "done":
                            self.activeJobs[spaceId]?.status = .done
                            self.loadSpaces()
                        default: break
                        }
                    } else if line.hasPrefix("TITLE:") {
                        self.activeJobs[spaceId]?.title = String(line.dropFirst(6))
                    }
                }
            }
        }

        proc.waitUntilExit()

        DispatchQueue.main.async {
            if proc.terminationStatus != 0 && self.activeJobs[spaceId]?.status != .done {
                // Read stderr for the real error message
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let errMsg = String(data: errData, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                // Also dump full error to debug log
                let debugLog = "CMD: \(self.pythonPath) \(args.joined(separator: " "))\nSTDERR:\n\(errMsg)\n"
                try? debugLog.write(toFile: "/tmp/soraji_error.txt", atomically: true, encoding: .utf8)
                let display = errMsg.isEmpty
                    ? "Process failed (exit \(proc.terminationStatus))"
                    : String(errMsg.suffix(300))
                self.activeJobs[spaceId]?.status = .error(display)
            } else if self.activeJobs[spaceId]?.status != .done {
                self.activeJobs[spaceId]?.status = .done
                self.loadSpaces()
            }
        }
    }

    // MARK: - File picker

    func pickLocalFile() -> String? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose an audio file to transcribe"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url.path
    }
}
