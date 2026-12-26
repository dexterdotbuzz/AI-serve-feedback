import AVFoundation
import SwiftUI

/// One picked video and what was found in it.
struct Edit: Codable, Identifiable, Equatable {
    let id: UUID
    /// Tells whether the same video is picked again. The app has no permission to look anything up with it.
    let assetID: String?
    let addedAt: Date
    let recordedAt: Date?
    let duration: Double
    /// The app's own copy of the recording, in the folder of this edit.
    let videoName: String
    var report: MatchReport?
    /// How long this device needed for each second of video.
    var pace: Double?
    /// Rallies the user took out.
    var removed: Set<Int> = []
    /// What was kept when both videos were last saved to the photo library.
    var savedRallies: [Int]?

    var kept: [Rally] { report?.rallies.filter { !removed.contains($0.id) } ?? [] }
    var isSaved: Bool { savedRallies != nil && savedRallies == kept.map(\.id) }
    var title: String { (recordedAt ?? addedAt).spoken }
    /// For file names, so that they sort by date.
    func day(in timeZone: TimeZone = .current) -> String { (recordedAt ?? addedAt).formatted(Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day()) }
}

/// Keeps every edit with its video in a folder of its own, out of the cloud backup, until the user deletes it.
@MainActor
final class EditStore: ObservableObject {
    @Published private(set) var edits: [Edit] = []
    @Published var error: String?
    private let root: URL

    init(root: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("AutoCut", isDirectory: true)) {
        self.root = root
        TemporaryVideos.clear()
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            var location = root
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try location.setResourceValues(values)
            for folder in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
                let record = folder.appendingPathComponent(Self.recordName)
                if FileManager.default.fileExists(atPath: record.path) {
                    do { edits.append(try JSONDecoder().decode(Edit.self, from: Data(contentsOf: record))) } catch { self.error = "有一筆剪輯紀錄無法讀取，其他紀錄仍可使用。" }
                } else if UUID(uuidString: folder.lastPathComponent) != nil {
                    // The app was closed before this video was completely in.
                    try FileManager.default.removeItem(at: folder)
                }
            }
            edits.sort { $0.addedAt > $1.addedAt }
        } catch { self.error = "無法讀取剪輯紀錄：\(error.localizedDescription)" }
    }

    /// How long this device needs for each second of video, once it has finished one.
    var pace: Double? { edits.lazy.compactMap(\.pace).first }

    func edit(_ id: UUID) -> Edit? { edits.first { $0.id == id } }
    func edit(of assetID: String?) -> Edit? { assetID.flatMap { id in edits.first { $0.assetID == id } } }
    func video(of edit: Edit) -> URL { folder(of: edit.id).appendingPathComponent(edit.videoName) }

    /// Takes over a video file. It is gone from its old place afterwards, also when it turns out to be of no use.
    func add(_ file: URL, assetID: String?) async throws -> Edit {
        defer { try? FileManager.default.removeItem(at: file) }
        let asset = AVURLAsset(url: file)
        let (duration, recordedAt) = try await asset.unlessCancelled {
            guard try await !asset.loadTracks(withMediaType: .video).isEmpty else { throw MatchError.noVideo }
            let (duration, created) = try await asset.load(.duration, .creationDate)
            return (duration.seconds, try await created?.load(.dateValue))
        }
        // Nothing waits from here on, so a cancelled import is either not there at all or was complete before.
        try Task.checkCancellation()
        let edit = Edit(
            id: UUID(), assetID: assetID, addedAt: Date(), recordedAt: recordedAt, duration: duration,
            videoName: "video." + (file.pathExtension.isEmpty ? "mov" : file.pathExtension.lowercased())
        )
        do {
            try FileManager.default.createDirectory(at: folder(of: edit.id), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: file, to: video(of: edit))
            try save(edit)
        } catch {
            try? FileManager.default.removeItem(at: folder(of: edit.id))
            throw error
        }
        edits.insert(edit, at: 0)
        return edit
    }

    func update(_ id: UUID, _ change: (inout Edit) -> Void) {
        guard let index = edits.firstIndex(where: { $0.id == id }) else { return }
        change(&edits[index])
        do { try save(edits[index]) } catch { self.error = "這次的修改沒有存下來：\(error.localizedDescription)" }
    }

    func remove(_ id: UUID) {
        do {
            try FileManager.default.removeItem(at: folder(of: id))
            edits.removeAll { $0.id == id }
        } catch { self.error = "無法刪除這筆剪輯：\(error.localizedDescription)" }
    }

    private static let recordName = "edit.json"

    private func folder(of id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }

    private func save(_ edit: Edit) throws {
        try JSONEncoder().encode(edit).write(to: folder(of: edit.id).appendingPathComponent(Self.recordName), options: .atomic)
    }
}

/// Videos on their way into or out of the app. They can be several gigabytes, so none may stay behind.
enum TemporaryVideos {
    private static let prefix = "ServeScope-video-"

    static func file(type: String = "mov") -> URL { folder().appendingPathExtension(type) }
    static func folder() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(prefix + UUID().uuidString) }

    /// Gives a recording a name like the others have, so that it is not cleared with what else the camera left behind.
    static func takeOver(_ video: URL) -> URL {
        let own = file(type: video.pathExtension)
        // If this fails there is no video under the new name, and whoever opens it says so.
        try? FileManager.default.moveItem(at: video, to: own)
        return own
    }

    /// For the start of the app, when none of them is in use.
    static func clear() { remove { $0.hasPrefix(prefix) || isFromCamera($0) } }

    /// The camera page of the system records into the same folder. A small picture of each recording always stays behind there,
    /// and the recording as well when the app ends before the page is closed.
    static func clearCamera() { remove(isFromCamera) }

    /// Something like 81995321111__0F8C6E5B-3C1D-4E2A-9B7F-5D6A1C2E3F40.MOV
    private static func isFromCamera(_ name: String) -> Bool {
        let parts = (name as NSString).deletingPathExtension.components(separatedBy: "__")
        return parts.count == 2 && Int(parts[0]) != nil && UUID(uuidString: parts[1]) != nil
    }

    private static func remove(_ isUseless: (String) -> Bool) {
        let folder = FileManager.default.temporaryDirectory
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where isUseless(name) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}
