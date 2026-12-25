import CoreTransferable
import Photos
import PhotosUI
import SwiftUI

/// Takes picked videos in and puts finished ones back. Neither needs permission to look through the photo library.
enum PhotoLibrary {
    struct NotAllowed: Error {}

    /// Reads a picked video, from iCloud if need be, into a temporary file.
    static func read(_ item: PhotosPickerItem, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try await read(progress: progress) { finish in
            item.loadTransferable(type: PickedVideo.self) { result in
                finish(result.flatMap { video in video.map { .success($0.file) } ?? .failure(MatchError.unreadable) })
            }
        }
    }

    /// - Parameter load: Starts loading and hands over the file later. It may stay silent once it is cancelled, so nobody waits for it then.
    static func read(progress: @escaping @Sendable (Double) -> Void, load: (@escaping (Result<URL, Error>) -> Void) -> Progress) async throws -> URL {
        let request = Request()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                request.begin(continuation)
                request.follow(load(request.finish), progress)
            }
        } onCancel: {
            request.cancel()
        }
    }

    /// Moves the files into the photo library.
    static func add(_ videos: [(file: URL, name: String)]) async throws {
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else { throw NotAllowed() }
        try await PHPhotoLibrary.shared().performChanges {
            for video in videos {
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = true
                options.originalFilename = video.name
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: video.file, options: options)
            }
        }
    }

    private struct PickedVideo: Transferable {
        let file: URL

        static var transferRepresentation: some TransferRepresentation {
            FileRepresentation(importedContentType: .movie) { received in
                // The system removes its own file as soon as this returns.
                let copy = TemporaryVideos.file(type: received.file.pathExtension)
                try FileManager.default.copyItem(at: received.file, to: copy)
                return PickedVideo(file: copy)
            }
        }
    }

    private final class Request: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: CheckedContinuation<URL, Error>?
        private var progress: Progress?
        private var watching: NSKeyValueObservation?
        private var isCancelled = false

        func begin(_ continuation: CheckedContinuation<URL, Error>) {
            let isLate = lock.withLock {
                waiting = continuation
                return isCancelled
            }
            if isLate { finish(.failure(CancellationError())) }
        }

        func follow(_ progress: Progress, _ report: @escaping @Sendable (Double) -> Void) {
            let isLate = lock.withLock {
                self.progress = progress
                if waiting != nil { watching = progress.observe(\.fractionCompleted) { progress, _ in report(progress.fractionCompleted) } }
                return isCancelled
            }
            if isLate { progress.cancel() }
        }

        func finish(_ result: Result<URL, Error>) {
            let (waiting, watching) = lock.withLock {
                defer { (self.waiting, self.watching) = (nil, nil) }
                return (self.waiting, self.watching)
            }
            watching?.invalidate()
            if let waiting { return waiting.resume(with: result) }
            // The user has stopped waiting, so a video that still arrives must not stay behind.
            if case .success(let file) = result { try? FileManager.default.removeItem(at: file) }
        }

        func cancel() {
            let progress = lock.withLock {
                isCancelled = true
                return self.progress
            }
            progress?.cancel()
            finish(.failure(CancellationError()))
        }
    }
}

/// Brings one picked video into the app.
@MainActor
final class VideoImport: ObservableObject {
    /// 0…1 while a video is being read.
    @Published private(set) var fraction: Double?
    /// Set when a video that was edited before is picked again. It may have been trimmed in Photos since, so the user decides.
    @Published var repeated: (item: PhotosPickerItem, edit: Edit)?
    private var task: Task<Void, Never>?

    func start(_ item: PhotosPickerItem, into store: EditStore, evenIfKnown: Bool = false, open: @escaping (UUID) -> Void) {
        guard fraction == nil else { return }
        if !evenIfKnown, let known = store.edit(of: item.itemIdentifier) { return repeated = (item, known) }
        fraction = 0
        task = Task {
            defer { fraction = nil }
            do {
                let file = try await PhotoLibrary.read(item) { value in
                    Task { @MainActor in if self.fraction != nil { self.fraction = value } }
                }
                if Task.isCancelled { return try FileManager.default.removeItem(at: file) }
                open(try await store.add(file, assetID: item.itemIdentifier).id)
            } catch {
                if !Task.isCancelled { store.error = Self.explain(error) }
            }
        }
    }

    func cancel() { task?.cancel() }

    private static func explain(_ error: Error) -> String {
        if (error as? CocoaError)?.code == .fileWriteOutOfSpace { return "手機空間不夠，放不下這支影片。清出空間後再選一次。" }
        return "這支影片沒有讀進來。請先在「照片」確認能播放；如果影片在 iCloud，也請確認網路，再選一次。"
    }
}
