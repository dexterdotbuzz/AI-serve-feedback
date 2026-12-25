import AVFoundation
import PhotosUI
import SwiftUI

/// Pick a video, and find the ones edited before.
struct CutPage: View {
    @ObservedObject var store: EditStore
    @ObservedObject var videoImport: VideoImport
    let open: (UUID) -> Void
    @State private var isPicking = false
    @State private var picked: PhotosPickerItem?
    @State private var removal: Edit?

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 14) {
                Label("裝置內剪輯 · 不限次數", systemImage: "lock.shield").font(.caption.weight(.semibold)).foregroundStyle(CourtStyle.accent)
                Text("只看打球，\n不看撿球。")
                    .font(.system(size: 36, weight: .bold, design: .rounded)).minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
                Text("選一支比賽、練球或上課的影片，撿球和休息會自動剪掉。")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 16) {
                CutIllustration().frame(height: 104).accessibilityHidden(true)
                if let fraction = videoImport.fraction { importing(fraction) } else { pickButton }
                Text("會剪出兩支：全部回合，和約一分鐘的精華。一小時以上的影片也可以。")
                    .font(.caption).foregroundStyle(.secondary)
            }.courtCard()
            if !store.edits.isEmpty { earlier }
        }
        .photosPicker(isPresented: $isPicking, selection: $picked, matching: .videos, preferredItemEncoding: .current, photoLibrary: .shared())
        .onChange(of: picked) { item in
            guard let item else { return }
            picked = nil
            videoImport.start(item, into: store, open: open)
        }
    }

    private var pickButton: some View {
        Button { isPicking = true } label: {
            Label("選擇影片", systemImage: "photo.on.rectangle.angled").frame(maxWidth: .infinity).padding(.vertical, 10)
        }
        .buttonStyle(.borderedProminent).foregroundStyle(CourtStyle.background).font(.headline)
        .accessibilityIdentifier("pickVideo")
        .confirmationDialog(
            "這支影片選過了", isPresented: Binding(get: { videoImport.repeated != nil }, set: { if !$0 { videoImport.repeated = nil } }),
            titleVisibility: .visible, presenting: videoImport.repeated
        ) { repeated in
            Button("打開上次那筆") { open(repeated.edit.id) }
            Button("重新讀取影片") { videoImport.start(repeated.item, into: store, evenIfKnown: true, open: open) }
        } message: { _ in Text("如果你在「照片」裡修剪過它，請重新讀取。") }
    }

    private func importing(_ fraction: Double) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("正在讀取影片").font(.subheadline.weight(.semibold))
                ProgressView(value: min(max(fraction, 0), 1))
                Text("影片在 iCloud 的話會先下載").font(.caption).foregroundStyle(.secondary)
            }
            Button("取消", action: videoImport.cancel).buttonStyle(.bordered)
        }
        .accessibilityIdentifier("importProgress")
    }

    private var earlier: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("剪過的影片").font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(store.edits) { edit in
                HStack(spacing: 4) {
                    Button { open(edit.id) } label: { EditRow(edit: edit, video: store.video(of: edit)) }.buttonStyle(.plain)
                    Button(role: .destructive) { removal = edit } label: { Image(systemName: "trash").frame(width: 44, height: 44) }
                        .accessibilityLabel("刪除這筆剪輯")
                        .removalDialog(Binding(get: { removal?.id == edit.id ? removal : nil }, set: { removal = $0 }), store: store)
                }.courtCard()
            }
        }
    }
}

/// What the app does, as a drawing: the stretches with play move together and the rest is gone.
private struct CutIllustration: View {
    private static let plays: [(start: Double, end: Double, hits: Int)] = [(0.04, 0.17, 3), (0.30, 0.50, 5), (0.60, 0.68, 2), (0.80, 0.94, 4)]

    var body: some View {
        Canvas { context, size in
            let bar = size.height * 0.36
            let below = size.height - bar
            context.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: size.width, height: bar), cornerRadius: 6), with: .color(Court.surround))
            var x: CGFloat = 0
            for play in Self.plays {
                let width = size.width * CGFloat(play.end - play.start)
                let before = CGRect(x: size.width * CGFloat(play.start), y: 0, width: width, height: bar)
                let after = CGRect(x: x, y: below, width: width, height: bar)
                var threads = Path()
                for (top, bottom) in [(before.minX, after.minX), (before.maxX, after.maxX)] {
                    threads.move(to: CGPoint(x: top, y: bar))
                    threads.addLine(to: CGPoint(x: bottom, y: below))
                }
                context.stroke(threads, with: .color(.white.opacity(0.18)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                for court in [before, after] {
                    context.fill(Path(roundedRect: court, cornerRadius: 4), with: .color(Court.ground))
                    Court.drawLines(in: court, hits: (1...play.hits).map { court.minX + court.width * CGFloat($0) / CGFloat(play.hits + 1) }, context: context)
                }
                x += width + 2
            }
            Court.drawBall(at: CGPoint(x: 14, y: below + bar / 2), radius: 7, context: context)
        }
    }
}

private struct EditRow: View {
    let edit: Edit
    let video: URL

    var body: some View {
        HStack(spacing: 14) {
            VideoPicture(video: video, time: edit.pictureTime, longestSide: 200)
                .frame(width: 60, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text(edit.title).font(.headline)
                Text(summary).font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    if edit.isSaved { Label("已存到相簿", systemImage: "checkmark").foregroundStyle(CourtStyle.accent) }
                    if let size = video.fileSizeText { Text("佔用 \(size)").foregroundStyle(.secondary) }
                }.font(.caption)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var summary: String {
        guard let report = edit.report else { return "還沒剪 · 原片 \(edit.duration.spoken)" }
        return (report.rallies.isEmpty ? "沒有找到回合" : "\(edit.kept.count) 個回合") + " · 原片 \(edit.duration.spoken)"
    }
}

/// One frame of a video, filling the space it gets.
struct VideoPicture: View {
    let video: URL
    let time: Double
    let longestSide: Double
    @State private var picture: UIImage?

    var body: some View {
        Color.clear
            .overlay { if let picture { Image(uiImage: picture).resizable().scaledToFill() } else { Court.surround } }
            .clipped()
            .accessibilityHidden(true)
            .task(id: video) {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: video))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: longestSide, height: longestSide)
                picture = try? await UIImage(cgImage: generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image)
            }
    }
}

extension Edit {
    /// A moment that shows play, for a still picture.
    var pictureTime: Double { kept.first?.shots.first ?? duration / 3 }
}

extension URL {
    var fileSizeText: String? {
        (try? resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0).formatted(.byteCount(style: .file)) }
    }
}

extension View {
    /// Asks before an edit goes, because the app's copy of the video goes with it.
    func removalDialog(_ edit: Binding<Edit?>, store: EditStore, afterwards: @escaping () -> Void = {}) -> some View {
        confirmationDialog(
            "刪除這筆剪輯？", isPresented: Binding(get: { edit.wrappedValue != nil }, set: { if !$0 { edit.wrappedValue = nil } }),
            titleVisibility: .visible, presenting: edit.wrappedValue
        ) { doomed in
            Button("刪除剪輯和 App 裡的影片", role: .destructive) {
                store.remove(doomed.id)
                afterwards()
            }
        } message: { doomed in
            Text("App 裡的原片副本\(store.video(of: doomed).fileSizeText.map { "（\($0)）" } ?? "")和剪輯結果會一起移除。相簿裡的影片不受影響。")
        }
    }
}
