import SwiftUI

@MainActor
final class CoachStore: ObservableObject {
    @Published var reports: [SessionReport] = []
    @Published var hand: RacketHand = .right
    @Published var angle: CameraAngle = .side
    @Published var isAnalyzing = false
    @Published var progress = 0.0
    @Published var error: String?
    @Published var selectedReport: SessionReport?
    private var worker: Task<SessionReport, Error>?
    let root: URL

    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ServeScope", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
            try TemporaryReportFiles.reclaim()
            var location = self.root
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try location.setResourceValues(values)
            for folder in try FileManager.default.contentsOfDirectory(at: self.root, includingPropertiesForKeys: nil) {
                let reportURL = folder.appendingPathComponent("report.json")
                if FileManager.default.fileExists(atPath: reportURL.path) {
                    do {
                        let report = try JSONDecoder().decode(SessionReport.self, from: Data(contentsOf: reportURL))
                        reports.append(report)
                    } catch { self.error = "有一筆練習紀錄無法讀取，其他紀錄仍可使用。" }
                } else if UUID(uuidString: folder.lastPathComponent) != nil {
                    // Reclaim only unfinished, app-owned sessions left by an interrupted process.
                    try FileManager.default.removeItem(at: folder)
                }
            }
            reports.sort { $0.date > $1.date }
        } catch { self.error = "無法讀取裝置上的練習紀錄：\(error.localizedDescription)" }
    }

    func folder(for report: SessionReport) -> URL { root.appendingPathComponent(report.id.uuidString, isDirectory: true) }
    func videoURL(for report: SessionReport) -> URL? { report.videoFileName.map { folder(for: report).appendingPathComponent($0) } }
    func previous(for report: SessionReport) -> SessionReport? {
        reports.first { $0.date < report.date && $0.hand == report.hand && $0.cameraAngle == report.cameraAngle && $0.hasRepeatableEvidence && report.hasRepeatableEvidence && $0.methodVersion == report.methodVersion }
    }

    func analyze(_ source: URL, removeSource: Bool = false) {
        guard !isAnalyzing else { return }
        isAnalyzing = true
        progress = 0
        let id = UUID()
        let folder = root.appendingPathComponent(id.uuidString, isDirectory: true)
        let currentHand = hand
        let currentAngle = angle
        worker = Task.detached(priority: .userInitiated) { [weak self] in
            let access = source.startAccessingSecurityScopedResource()
            defer {
                if access { source.stopAccessingSecurityScopedResource() }
                if removeSource { try? FileManager.default.removeItem(at: source) }
            }
            try Task.checkCancellation()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let video = folder.appendingPathComponent("video.\(source.pathExtension.lowercased() == "mov" ? "mov" : "mp4")")
            try FileManager.default.copyItem(at: source, to: video)
            try Task.checkCancellation()
            var report = try await VideoAnalyzer.analyze(url: video, folder: folder, hand: currentHand, angle: currentAngle) { value in
                Task { @MainActor [weak self] in self?.progress = value }
            }
            try Task.checkCancellation()
            report.id = id
            report.videoFileName = video.lastPathComponent
            try JSONEncoder().encode(report).write(to: folder.appendingPathComponent("report.json"), options: .atomic)
            return report
        }
        Task {
            do {
                guard let worker else { return }
                let report = try await worker.value
                reports.insert(report, at: 0)
                selectedReport = report
            } catch {
                try? FileManager.default.removeItem(at: folder)
                if !(error is CancellationError) { self.error = error.localizedDescription }
            }
            worker = nil
            isAnalyzing = false
        }
    }

    func cancel() { worker?.cancel() }

    func delete(_ report: SessionReport) {
        do {
            try FileManager.default.removeItem(at: folder(for: report))
            try TemporaryReportFiles.remove(TemporaryReportFiles.url(for: report.id))
            reports.removeAll { $0.id == report.id }
        } catch { self.error = "無法刪除這筆練習：\(error.localizedDescription)" }
    }
}

enum TemporaryReportFiles {
    static func url(for id: UUID) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ServeScope-\(id.uuidString).html")
    }

    static func remove(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    static func reclaim() throws {
        for url in try FileManager.default.contentsOfDirectory(at: FileManager.default.temporaryDirectory, includingPropertiesForKeys: nil) {
            let stem = url.deletingPathExtension().lastPathComponent
            guard url.pathExtension == "html", stem.hasPrefix("ServeScope-"),
                  UUID(uuidString: String(stem.dropFirst("ServeScope-".count))) != nil else { continue }
            try remove(url)
        }
    }
}
