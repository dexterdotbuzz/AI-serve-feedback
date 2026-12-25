import SwiftUI

/// One video: before, during and after editing.
struct EditScreen: View {
    let id: UUID
    @ObservedObject var store: EditStore
    @StateObject private var job = CutJob()

    var body: some View {
        Group {
            if let edit = store.edit(id) {
                if job.isRunning {
                    CuttingView(edit: edit, job: job).navigationBarBackButtonHidden()
                } else if edit.report != nil {
                    ReviewScreen(edit: edit, store: store) { job.start(edit, in: store) }
                } else {
                    ReadyView(edit: edit, video: store.video(of: edit), pace: store.pace) { job.start(edit, in: store) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CourtStyle.background)
        .navigationTitle(store.edit(id)?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .alert("沒有剪完", isPresented: Binding(get: { job.problem != nil }, set: { if !$0 { job.problem = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(job.problem ?? "") }
    }
}

/// Fills the screen, and scrolls when large text or a phone held sideways leave too little room.
private struct FullPage<Content: View>: View {
    @ViewBuilder let content: (CGSize) -> Content

    var body: some View {
        GeometryReader { space in
            ScrollView {
                VStack(spacing: 20) { content(space.size) }
                    .frame(maxWidth: 560)
                    .padding(24)
                    .frame(maxWidth: .infinity, minHeight: space.size.height)
            }
        }
    }
}

private struct ReadyView: View {
    let edit: Edit
    let video: URL
    let pace: Double?
    let start: () -> Void

    var body: some View {
        FullPage { space in
            VideoPicture(video: video, time: edit.pictureTime, longestSide: 1200)
                .frame(height: max(160, space.height * 0.45))
                .clipShape(RoundedRectangle(cornerRadius: 18))
            Text("原片 \(edit.duration.spoken)").font(.title3.weight(.semibold))
            Button(action: start) {
                Label("自動剪輯", systemImage: "scissors").frame(maxWidth: .infinity).padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent).foregroundStyle(CourtStyle.background).font(.headline)
            .accessibilityIdentifier("startCut")
            Text(note).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
    }

    private var note: String {
        let promise = "全部在這台裝置上處理，影片不會上傳。"
        guard let pace else { return promise }
        return "大約需要 \(max(1, Int((edit.duration * pace / 60).rounded(.up)))) 分鐘。" + promise
    }
}

private struct CuttingView: View {
    let edit: Edit
    @ObservedObject var job: CutJob
    @State private var isAsking = false

    var body: some View {
        FullPage { _ in
            VStack(spacing: 4) {
                Text(job.fraction, format: .percent.precision(.fractionLength(0)))
                    .font(.system(size: 72, weight: .bold, design: .rounded)).monospacedDigit()
                    .accessibilityIdentifier("cutProgress")
                Text(job.phase == .watching ? "正在看揮拍" : "正在聽擊球聲").font(.headline)
                Text(remaining).font(.subheadline).foregroundStyle(.secondary)
            }
            VStack(spacing: 8) {
                ActivityCourt(duration: edit.duration, sounds: job.sounds, watched: job.phase == .watching ? job.fraction : 0)
                Text("白線越高，那段的擊球聲越多").font(.caption).foregroundStyle(.secondary).opacity(job.sounds.isEmpty ? 0 : 1)
            }
            Text("請讓這個畫面開著，螢幕不會自動關。切到別的 App 會先暫停，回來再接著剪。")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("取消", role: .cancel) { isAsking = true }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("cancelCut")
                .confirmationDialog("要停止剪輯嗎？", isPresented: $isAsking, titleVisibility: .visible) {
                    Button("停止", role: .destructive, action: job.cancel)
                    Button("繼續剪", role: .cancel) {}
                } message: { Text("停止後，下次要從頭開始。") }
        }
    }

    private var remaining: String {
        guard let seconds = job.secondsLeft else { return " " }
        return seconds < 50 ? "不到 1 分鐘" : "大約還要 \(Int((seconds / 60).rounded(.up))) 分鐘"
    }
}

/// The whole video as one court. The lines show where the ball was heard, and the court fills as the pictures are checked.
private struct ActivityCourt: View {
    let duration: Double
    let sounds: [Double]
    let watched: Double

    var body: some View {
        Canvas { context, size in
            let court = CGRect(origin: .zero, size: size)
            context.fill(Path(roundedRect: court, cornerRadius: 10), with: .color(Court.surround))
            var done = context
            done.clip(to: Path(roundedRect: court, cornerRadius: 10))
            done.fill(Path(CGRect(x: 0, y: 0, width: size.width * CGFloat(watched), height: size.height)), with: .color(Court.ground))
            Court.drawLines(in: court, hits: [], context: context)

            let slots = 64
            var counts = [Int](repeating: 0, count: slots)
            for sound in sounds { counts[min(slots - 1, max(0, Int(sound / max(duration, 1) * Double(slots))))] += 1 }
            guard let most = counts.max(), most > 0 else { return }
            for (slot, count) in counts.enumerated() where count > 0 {
                let height = (size.height - 16) * CGFloat(max(0.12, (Double(count) / Double(most)).squareRoot()))
                let x = size.width * CGFloat((Double(slot) + 0.5) / Double(slots))
                context.fill(Path(roundedRect: CGRect(x: x - 1.25, y: (size.height - height) / 2, width: 2.5, height: height), cornerRadius: 1), with: .color(.white))
            }
        }
        .frame(height: 72)
        .accessibilityHidden(true)
    }
}
