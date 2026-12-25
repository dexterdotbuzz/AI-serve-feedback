import AVFoundation
import SwiftUI

/// The two finished videos of one edit: what is in them, and saving them.
@MainActor
final class ReviewModel: ObservableObject {
    enum Version: CaseIterable {
        case all, highlight
        var name: String { self == .all ? "全部回合" : "精華" }
    }

    let screen = MontagePlayer()
    @Published private(set) var version = Version.all
    /// Both videos exactly as they will be saved.
    @Published private(set) var montages: [Version: Montage] = [:]
    @Published private(set) var problem: String?
    /// 0…1 while the files are being written.
    @Published private(set) var saving: Double?
    @Published private(set) var saveProblem: SaveProblem?
    private let deliver: ([(file: URL, name: String)]) async throws -> Void
    private var editor: MontageEditor?
    private var revision = 0
    private var saveTask: Task<Void, Never>?

    enum SaveProblem: Equatable {
        case noAccess
        case noSpace(missing: Int64)
        case other(String)

        var text: String {
            switch self {
            case .noAccess: return "還沒允許把影片加入相簿。請到「設定」打開「照片」權限，再存一次。"
            case .noSpace(let missing): return "手機空間不夠，還差 \(missing.formatted(.byteCount(style: .file)))。"
            case .other(let reason): return "沒有存成功，請再按一次。（\(reason)）"
            }
        }
    }

    /// - Parameter deliver: Where finished files go.
    init(deliver: @escaping ([(file: URL, name: String)]) async throws -> Void = PhotoLibrary.add) { self.deliver = deliver }

    var isSaving: Bool { saving != nil }

    func open(_ edit: Edit, in store: EditStore) async {
        guard editor == nil else { return }
        let asset = AVURLAsset(url: store.video(of: edit))
        do {
            let opened = try await asset.unlessCancelled { try await MontageEditor(asset: asset) }
            // Whoever leaves stops it up to here. After that it is completed, because a page that comes back does not open the video twice.
            try Task.checkCancellation()
            editor = opened
            problem = nil
            await assemble(edit.id, in: store)
        } catch {
            if !Task.isCancelled { problem = "這支影片讀不出來。" }
        }
    }

    // MARK: What is in which version

    func length(_ version: Version) -> Double { montages[version]?.duration ?? 0 }

    /// The stretch of a rally that is in the version on screen, in the time of the original video.
    func stretch(of rally: Rally) -> ClosedRange<Double>? {
        montages[version]?.parts.first { $0.rally == rally.id }?.stretch
    }

    /// All rallies, including the ones taken out, so that they can be put back. The highlight lists only its own.
    func listed(_ edit: Edit) -> [Rally] {
        version == .all ? edit.report?.rallies ?? [] : edit.kept.filter { stretch(of: $0) != nil }
    }

    // MARK: Changing it

    func show(_ version: Version) {
        self.version = version
        if let montage = montages[version] { screen.show(montage, from: 0) }
    }

    /// Takes a rally out, or puts it back, and goes on with the next one.
    func toggle(_ rally: Int, of edit: Edit, in store: EditStore) async {
        guard !isSaving else { return }
        saveProblem = nil
        store.update(edit.id) { if $0.removed.remove(rally) == nil { $0.removed.insert(rally) } }
        await assemble(edit.id, in: store)
    }

    /// Always from what is stored: a rally can be taken out while the video is still being opened.
    private func assemble(_ id: UUID, in store: EditStore) async {
        guard let editor, let edit = store.edit(id) else { return }
        revision += 1
        let asked = revision
        do {
            let all = try await editor.montage(of: edit.kept.map(\.clip))
            let highlight = try await editor.montage(of: HighlightPicker.pick(from: edit.kept))
            // Another rally was taken out in the meantime; that change brings its own result.
            guard asked == revision else { return }
            let wasPlaying = screen.isPlaying
            let current = screen.currentPart?.rally ?? 0
            montages = [.all: all, .highlight: highlight]
            guard let montage = montages[version] else { return }
            screen.show(montage, from: montage.parts.first { $0.rally >= current }?.start ?? 0)
            if wasPlaying { screen.player.play() }
        } catch {
            problem = "這支影片讀不出來。"
        }
    }

    // MARK: Saving

    func startSaving(_ edit: Edit, in store: EditStore) {
        guard saveTask == nil else { return }
        saveTask = Task {
            await save(edit, in: store)
            saveTask = nil
        }
    }

    func cancelSaving() { saveTask?.cancel() }

    func save(_ shown: Edit, in store: EditStore) async {
        // The page may not have been drawn again since the last change, so what it hands over can be out of date.
        guard let editor, !isSaving, let edit = store.edit(shown.id) else { return }
        screen.player.pause()
        saving = 0
        saveProblem = nil
        UIApplication.shared.isIdleTimerDisabled = true
        let grace = BackgroundGrace()
        let folder = TemporaryVideos.folder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            grace.end()
            UIApplication.shared.isIdleTimerDisabled = false
            saving = nil
        }
        do {
            // A rally may have been taken out just now, so that the videos do not know yet.
            let kept = edit.kept.map(\.id)
            if montages[.all]?.parts.map(\.rally) != kept { await assemble(edit.id, in: store) }
            guard montages[.all]?.parts.map(\.rally) == kept else { return }
            let montages = Version.allCases.compactMap { version in self.montages[version].map { (name: version.name, montage: $0) } }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let missing = try missingSpace(for: montages.reduce(0) { $0 + $1.montage.estimatedBytes }, in: folder) { return saveProblem = .noSpace(missing: missing) }

            let total = montages.reduce(0) { $0 + $1.montage.duration }
            var finished = 0.0
            var files: [(file: URL, name: String)] = []
            for (name, montage) in montages {
                let file = folder.appendingPathComponent("\(name).mov")
                let before = finished
                try await editor.write(montage, to: file) { fraction in
                    Task { @MainActor in if self.saving != nil { self.saving = min(1, (before + fraction * montage.duration) / total) } }
                }
                finished += montage.duration
                files.append((file, "\(edit.day()) \(name).mov"))
            }
            try Task.checkCancellation()
            try await deliver(files)
            store.update(edit.id) { $0.savedRallies = kept }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch is PhotoLibrary.NotAllowed {
            saveProblem = .noAccess
        } catch {
            if !Task.isCancelled { saveProblem = .other(error.localizedDescription) }
        }
    }

    /// Lets saving go on for a while after the app was left.
    @MainActor
    private final class BackgroundGrace {
        private var task = UIBackgroundTaskIdentifier.invalid

        init() { task = UIApplication.shared.beginBackgroundTask { [weak self] in self?.end() } }

        func end() {
            guard task != .invalid else { return }
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
    }

    private func missingSpace(for bytes: Int64, in folder: URL) throws -> Int64? {
        let needed = bytes + bytes / 10 + 100_000_000
        guard let free = try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage, free < needed else { return nil }
        return needed - free
    }
}
