import AVKit
import SwiftUI

struct ReportView: View {
    let report: SessionReport
    @ObservedObject var store: CoachStore
    var prepareRetest: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var replay: ReportReplay?
    @State private var comparison: ServeReferenceSelection?
    @State private var share: ShareFile?

    private var coaching: ReportCoaching { ReportCoaching(report: report) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    summary
                    if report.serves.isEmpty {
                        retake
                    } else {
                        ForEach(report.serves.indices, id: \.self) { index in
                            serveCard(index: index)
                        }
                        practice
                        if let previous = store.previous(for: report) {
                            historyComparison(previous)
                        }
                    }
                    technicalDetails
                }
                .frame(maxWidth: 660)
                .padding(18)
                .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("reportContent")
            .background(CourtStyle.background)
            .navigationTitle("發球教練報告")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        do { share = ShareFile(url: try ReportExporter.export(report, folder: store.folder(for: report))) }
                        catch { store.error = error.localizedDescription }
                    } label: { Label("分享報告", systemImage: "square.and.arrow.up") }
                    .accessibilityIdentifier("exportReport")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("closeReport")
                }
            }
            .sheet(item: $replay) { ReportReplayView(replay: $0) }
            .sheet(item: $comparison) { selection in
                ServeReferenceView(selection: selection, coaching: coaching, folder: store.folder(for: report))
            }
            .sheet(item: $share) { file in
                ShareSheet(url: file.url).onDisappear { try? TemporaryReportFiles.remove(file.url) }
            }
            .alert("無法匯出報告", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
                Button("知道了", role: .cancel) { store.error = nil }
            } message: { Text(store.error ?? "") }
        }
        .tint(CourtStyle.accent)
        .preferredColorScheme(.dark)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("\(report.hand.title)持拍 · \(report.cameraAngle.title) · \(report.serves.count) 次可讀發球")
                .font(.subheadline).foregroundStyle(.secondary)
            Text(report.qualityTitle)
                .font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("reportQuality")
            if let focus = coaching.focus {
                Text(coaching.headline).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text("下一球口令 · \(focus.stage.cue)").foregroundStyle(CourtStyle.accent)
            }
        }
    }

    private var retake: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("這次先調整拍攝方式").font(.title2.bold())
            ForEach(coaching.retakeGuidance, id: \.self) { Text($0) }
            retakeButton
        }.frame(maxWidth: .infinity, alignment: .leading).courtCard()
    }

    private func serveCard(index: Int) -> some View {
        let serve = report.serves[index]
        let tips = coaching.tips(at: index)
        let highlighted = tips.first?.stage ?? .reach
        let segment = ServeReplaySegment(serve: serve)
        let video = replayURL
        let actions = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .firstTextBaseline) {
                Text("第 \(index + 1) 球").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("reportServe-\(index + 1)")
                Spacer()
                Text(serve.confidence >= 0.7 ? "證據較完整" : "片段待確認")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(tips) { tip in
                Text(tip.visualObservation).font(.subheadline)
            }
            if let first = tips.first {
                Text(first.cue).font(.subheadline.weight(.semibold)).foregroundStyle(CourtStyle.accent)
            } else {
                Text("本次沒有對這球標出調整重點。").font(.subheadline).foregroundStyle(.secondary)
            }
            evidenceFrame(coaching, stage: highlighted, index: index, height: 156)
            actions {
                if let video, let segment {
                    Button {
                        replay = ReportReplay(url: video, segment: segment, title: "第 \(index + 1) 球原片")
                    } label: {
                        Label("播放第 \(index + 1) 球", systemImage: "play.fill")
                            .frame(minHeight: 32)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("playServe-\(index + 1)")
                }
                Button {
                    comparison = ServeReferenceSelection(index: index, stage: highlighted)
                } label: {
                    Label("真人對照", systemImage: "rectangle.split.2x1")
                        .frame(minHeight: 32)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("compareServe-\(index + 1)")
            }
            if video == nil || segment == nil {
                Text(video == nil ? "原片已無法取得，可回看儲存的影格。" : "這球的片段時間無法定位。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            DisclosureGroup("查看四階段影格") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10),
                                          count: dynamicTypeSize.isAccessibilitySize ? 1 : 2), spacing: 12) {
                    ForEach(ServeStage.allCases) { stage in
                        evidenceFrame(coaching, stage: stage, index: index, height: 105)
                    }
                }.padding(.top, 8)
            }
            .accessibilityIdentifier("serveStages-\(index + 1)")
        }
        .frame(maxWidth: .infinity, alignment: .leading).courtCard()
    }

    private var practice: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(coaching.focus == nil ? "一般練習" : "下一組可以這樣練").font(.headline)
            Text(coaching.drill)
            if coaching.focus != nil {
                Text("依本次畫面提示挑出的預設練習。").font(.caption).foregroundStyle(.secondary)
            }
            retakeButton
        }.frame(maxWidth: .infinity, alignment: .leading).courtCard()
    }

    private func historyComparison(_ previous: SessionReport) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("回看上次與這次", systemImage: "arrow.left.arrow.right").font(.headline)
            if let before = previous.serves.firstIndex(where: { $0.confidence >= 0.7 }),
               let after = report.serves.firstIndex(where: { $0.confidence >= 0.7 }) {
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 9))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: 9))
                layout {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("上次 · \(previous.date.formatted(date: .abbreviated, time: .omitted))")
                        evidenceFrame(ReportCoaching(report: previous), stage: coaching.focusStage, index: before, height: 100)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("這次")
                        evidenceFrame(coaching, stage: coaching.focusStage, index: after, height: 100)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.font(.caption)
            }
            Text("依相同持拍手與鏡位設定配對，各取一球的同階段影格。比較時請確認拍攝距離相近。")
                .font(.caption).foregroundStyle(.secondary)
            if let before = previous.medianReach, let after = report.medianReach {
                DisclosureGroup("兩次練習的伸展高度") {
                    Text("手腕伸展高度中位數：\(before.formatted(.number.precision(.fractionLength(2)))) → \(after.formatted(.number.precision(.fractionLength(2)))) 倍髖肩距離。拍攝條件會影響數值。")
                        .font(.caption).foregroundStyle(.secondary).padding(.top, 5)
                }.font(.subheadline)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).courtCard()
    }

    private func evidenceFrame(_ model: ReportCoaching, stage: ServeStage, index: Int, height: CGFloat) -> some View {
        ReportEvidenceFrame(evidence: model.evidence(for: stage, at: index), folder: store.folder(for: model.report),
                            hand: model.report.hand, stage: stage, height: height)
    }

    private var technicalDetails: some View {
        DisclosureGroup("技術資料與拍攝品質") {
            VStack(alignment: .leading, spacing: 9) {
                Text("關鍵關節可讀 \(Int(report.coverage * 100))% · \(report.analyzedFrames) 個影格")
                if let reach = report.medianReach { Text("手腕伸展高度 · \(reach.formatted(.number.precision(.fractionLength(2)))) 倍髖肩距離") }
                if let elbow = report.medianElbow { Text("推估觸球肘角 · 約 \(elbow.formatted(.number.precision(.fractionLength(0))))°") }
                if let knee = report.medianKnee { Text("獎盃姿勢膝角 · 約 \(knee.formatted(.number.precision(.fractionLength(0))))°") }
                if let spread = report.reachSpread { Text("伸展高度標準差 · \(spread.formatted(.number.precision(.fractionLength(2))))") }
                if !report.serves.isEmpty { Text("2D 角度誤差可能超過 ±10°。") }
                ForEach(report.tips) { Text($0.observation) }
                ForEach(report.limitations, id: \.self) { Text($0) }
            }.font(.footnote).foregroundStyle(.secondary).padding(.top, 8)
        }.font(.subheadline)
    }

    private var replayURL: URL? {
        guard let url = store.videoURL(for: report), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    private var retakeButton: some View {
        Button {
            store.hand = report.hand
            store.angle = report.cameraAngle
            prepareRetest()
            dismiss()
        } label: {
            Label("回到拍攝設定", systemImage: "viewfinder").frame(minHeight: 30)
        }.buttonStyle(.bordered).accessibilityIdentifier("reportRetest")
    }
}

struct ReportEvidenceFrame: View {
    let evidence: (frame: PoseFrame, imageName: String?)?
    let folder: URL
    let hand: RacketHand
    let stage: ServeStage
    let height: CGFloat

    var body: some View {
        let image = evidence?.imageName.flatMap { UIImage(contentsOfFile: folder.appendingPathComponent($0).path) }
        VStack(alignment: .leading, spacing: 5) {
            if let evidence, let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
                    .overlay { SkeletonOverlay(frame: evidence.frame, hand: hand) }
                    .frame(maxWidth: .infinity, maxHeight: height)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)
            }
            if let evidence {
                Text("\(stage.title) · \(evidence.frame.time.formatted(.number.precision(.fractionLength(2)))) 秒")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                if image == nil { Text("影格未儲存").font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
}

struct ReportReplay: Identifiable {
    let id = UUID()
    let url: URL
    let segment: ServeReplaySegment?
    let title: String
}

struct ReportReplayView: View {
    let replay: ReportReplay
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var failed = false
    @State private var seeking = false
    @State private var playbackRate: Float = 1

    private var start: CMTime { replay.segment?.start ?? .zero }

    var body: some View {
        NavigationStack {
            VStack {
                if let player {
                    SegmentVideo(player: player)
                    HStack {
                        ForEach([Float(0.25), 0.5, 1], id: \.self) { rate in
                            Button("\(rate.formatted())×") { play(player, at: rate) }
                                .buttonStyle(.bordered)
                                .accessibilityLabel("以 \(rate.formatted()) 倍速度播放")
                        }
                        Button("暫停") { player.pause() }.buttonStyle(.bordered)
                    }.disabled(seeking).padding(8)
                    Button("從頭重播") { play(player, at: playbackRate, fromStart: true) }
                        .disabled(seeking).padding(.bottom)
                } else if failed {
                    Label("無法播放這段影片", systemImage: "exclamationmark.circle")
                } else {
                    ProgressView("正在準備影片")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(CourtStyle.background)
            .navigationTitle(replay.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
            .task {
                let asset = AVURLAsset(url: replay.url)
                do {
                    let duration = try await asset.load(.duration)
                    let end = replay.segment?.end ?? duration
                    guard duration.isNumeric, end > start, end <= duration,
                          try await asset.load(.isPlayable) else { failed = true; return }
                    try Task.checkCancellation()
                    let item = AVPlayerItem(asset: asset)
                    item.forwardPlaybackEndTime = end
                    let active = AVPlayer(playerItem: item)
                    player = active
                    play(active, at: 1, fromStart: true)
                } catch is CancellationError {
                    return
                } catch { failed = true }
            }
            .onDisappear {
                player?.pause()
                player?.currentItem?.cancelPendingSeeks()
                player = nil
            }
        }
    }

    private func play(_ active: AVPlayer, at rate: Float, fromStart: Bool = false) {
        playbackRate = rate
        let now = active.currentTime()
        let end = active.currentItem?.forwardPlaybackEndTime ?? .positiveInfinity
        guard fromStart || now < start || now >= end else {
            active.playImmediately(atRate: rate)
            return
        }
        seeking = true
        active.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero) { finished in
            Task { @MainActor in
                guard player === active else { return }
                seeking = false
                if finished {
                    active.playImmediately(atRate: rate)
                } else if active.currentItem?.status == .failed {
                    player = nil
                    failed = true
                }
            }
        }
    }
}

private struct SegmentVideo: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.showsPlaybackControls = false
        controller.allowsPictureInPicturePlayback = false
        controller.player = player
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        controller.player = player
    }
}

enum Skeleton {
    static let bones = [("leftWrist", "leftElbow"), ("leftElbow", "leftShoulder"),
                        ("rightWrist", "rightElbow"), ("rightElbow", "rightShoulder"),
                        ("leftShoulder", "rightShoulder"), ("leftShoulder", "leftHip"),
                        ("rightShoulder", "rightHip"), ("leftHip", "rightHip"),
                        ("leftHip", "leftKnee"), ("leftKnee", "leftAnkle"),
                        ("rightHip", "rightKnee"), ("rightKnee", "rightAnkle")]
}

struct SkeletonOverlay: View {
    let frame: PoseFrame
    let hand: RacketHand
    var body: some View {
        Canvas { context, size in
            for (a, b) in Skeleton.bones {
                guard let p = frame.joints[a], let q = frame.joints[b], p.confidence >= 0.5, q.confidence >= 0.5 else { continue }
                var path = Path()
                path.move(to: CGPoint(x: p.x * size.width, y: (1 - p.y) * size.height))
                path.addLine(to: CGPoint(x: q.x * size.width, y: (1 - q.y) * size.height))
                let racketArm = a == hand.joint("Wrist") || a == hand.joint("Elbow")
                context.stroke(path, with: .color(racketArm ? .orange : CourtStyle.accent), lineWidth: 2)
            }
            for point in frame.joints.values where point.confidence >= 0.5 {
                let x = CGFloat(point.x) * size.width
                let y = CGFloat(1 - point.y) * size.height
                context.fill(Path(ellipseIn: CGRect(x: x - 2, y: y - 2, width: 4, height: 4)), with: .color(.white))
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct ShareFile: Identifiable { let id = UUID(); let url: URL }
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in try? TemporaryReportFiles.remove(url) }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

@MainActor
enum ReportExporter {
    static func export(_ report: SessionReport, folder: URL) throws -> URL {
        let coaching = ReportCoaching(report: report)
        var html = """
        <!doctype html><html lang='zh-Hant'><head><meta charset='utf-8'>
        <meta name='viewport' content='width=device-width,initial-scale=1'>
        <title>ServeScope 發球教練報告</title>
        <style>
        body{font:16px/1.65 system-ui;max-width:760px;margin:24px auto;padding:0 16px;background:#091613;color:#edf1e8}
        h1,h2,h3{line-height:1.3}h2,a,strong{color:#ccf552}
        section{padding:16px;margin:16px 0;background:#14251f;border-radius:12px}
        .pair{display:grid;grid-template-columns:1fr 1fr;gap:12px;align-items:start}
        figure{margin:0;min-width:0}img{display:block;width:100%;height:auto;border-radius:8px}
        summary{cursor:pointer}p:empty{display:none}
        :target{outline:2px solid #ccf552;outline-offset:4px}
        @media(max-width:370px){.pair{grid-template-columns:1fr}}
        @media print{body{background:white;color:black}section{background:#eee}h2,a,strong{color:#213b21}}
        </style></head><body><header><h1>ServeScope 發球教練報告</h1>
        """
        html += "<p>\(report.date.formatted()) · \(report.hand.title)持拍 · \(report.cameraAngle.title) · \(report.serves.count) 次可讀發球</p><p>\(report.qualityTitle)</p></header>"
        if report.serves.isEmpty {
            html += "<section><h2>這次先調整拍攝方式</h2>"
            html += coaching.retakeGuidance.map { "<p>\($0)</p>" }.joined()
            html += "</section>"
        } else {
            if let focus = coaching.focus {
                html += "<section><h2>\(coaching.headline)</h2><p><strong>下一球口令 · \(focus.stage.cue)</strong></p>"
                html += "<p>\(coaching.evidenceStatus) · \(links(for: focus, coaching: coaching))</p></section>"
            }
            for index in report.serves.indices {
                let tips = coaching.tips(at: index)
                let featured = tips.first?.stage ?? .reach
                html += "<section><h2>第 \(index + 1) 球</h2>"
                if tips.isEmpty { html += "<p>本次沒有對這球標出調整重點。</p>" }
                for tip in tips {
                    guard let evidence = coaching.evidence(for: tip.stage, at: index) else { continue }
                    html += "<p>\(tip.visualObservation) <a href='#\(anchor(tip.stage, index))'>第 \(index + 1) 球 · \(timestamp(evidence.frame))</a></p>"
                }
                if let first = tips.first { html += "<p><strong>\(first.cue)</strong></p>" }
                if let evidence = coaching.evidence(for: featured, at: index) {
                    html += try evidenceFigure(featured, index: index, evidence: evidence, hand: report.hand, folder: folder)
                }
                let openDetails = tips.contains { $0.stage != featured } ? " open" : ""
                html += "<details\(openDetails)><summary>查看其餘階段影格</summary><div class='pair'>"
                for stage in ServeStage.allCases where stage != featured {
                    guard let evidence = coaching.evidence(for: stage, at: index) else { continue }
                    html += try evidenceFigure(stage, index: index, evidence: evidence, hand: report.hand, folder: folder)
                }
                html += "</div></details></section>"
            }
            let heading = coaching.focus == nil ? "一般練習" : "下一組可以這樣練"
            html += "<section><h2>\(heading)</h2><p>\(coaching.drill)</p>"
            if coaching.focus != nil { html += "<p>依本次畫面提示挑出的預設練習。</p>" }
            html += "</section>"
        }
        html += "<details><summary>技術資料與拍攝品質</summary>"
        html += report.tips.map { "<p>\($0.observation)</p>" }.joined()
        html += report.limitations.map { "<p>\($0)</p>" }.joined()
        html += "</details><footer><p>發球教學檢查點 · Rate My Tennis (MIT) · Apple Vision 2D 骨架 · ServeScope \(report.methodVersion)</p></footer></body></html>"
        let url = TemporaryReportFiles.url(for: report.id)
        try Data(html.utf8).write(to: url, options: .atomic)
        return url
    }

    private static func anchor(_ stage: ServeStage, _ index: Int) -> String { "evidence-\(stage.id)-\(index + 1)" }

    private static func timestamp(_ frame: PoseFrame) -> String { String(format: "%.2f 秒", frame.time) }

    private static func links(for tip: CoachingTip, coaching: ReportCoaching) -> String {
        let links = coaching.shotIndices(for: tip).compactMap { index -> String? in
            guard let evidence = coaching.evidence(for: tip.stage, at: index) else { return nil }
            return "<a href='#\(anchor(tip.stage, index))'>第 \(index + 1) 球 · \(timestamp(evidence.frame))</a>"
        }
        return links.joined(separator: "、")
    }

    private static func evidenceFigure(
        _ stage: ServeStage, index: Int, evidence: (frame: PoseFrame, imageName: String?),
        hand: RacketHand, folder: URL
    ) throws -> String {
        let id = " id='\(anchor(stage, index))'"
        let caption = "\(stage.title) · 第 \(index + 1) 球 · \(timestamp(evidence.frame))"
        guard let name = evidence.imageName else { return "<figure\(id)><figcaption>\(caption) · 影格未儲存</figcaption></figure>" }
        guard let image = UIImage(contentsOfFile: folder.appendingPathComponent(name).path) else { throw AnalysisError.unreadable }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let annotated = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(at: .zero)
            for (a, b) in Skeleton.bones {
                guard let p = evidence.frame.joints[a], let q = evidence.frame.joints[b], p.confidence >= 0.5, q.confidence >= 0.5 else { continue }
                let path = UIBezierPath()
                path.move(to: CGPoint(x: p.x * image.size.width, y: (1 - p.y) * image.size.height))
                path.addLine(to: CGPoint(x: q.x * image.size.width, y: (1 - q.y) * image.size.height))
                (a == hand.joint("Wrist") || a == hand.joint("Elbow") ? UIColor.orange : UIColor.green).setStroke()
                path.lineWidth = max(2, image.size.width / 250)
                path.stroke()
            }
        }
        guard let data = annotated.jpegData(compressionQuality: 0.85) else { throw AnalysisError.unreadable }
        return "<figure\(id)><figcaption>\(caption)</figcaption><img alt='\(stage.title)骨架畫面' src='data:image/jpeg;base64,\(data.base64EncodedString())'></figure>"
    }
}

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text("每個判斷，都有依據。").font(.largeTitle.bold())
                    Text("自動剪輯先聽影片裡的擊球聲，再用 Apple Vision 看近端球員有沒有揮拍，留下有打到球的回合。")
                    Text("發球分析使用 Apple Vision 在 iPhone 或 iPad 內辨識人體關節，結合 Rate My Tennis 的發球檢查點、證據規則與帶次數的練習建議。")
                    Text("你的資料，由你掌握。").font(.title2.bold())
                    Text("沒有註冊、追蹤器、廣告或分析伺服器。你選的影片、剪輯結果、骨架與報告只保存在這台裝置的 App 私有空間，並排除雲端備份。你可以隨時刪除剪輯或練習紀錄，App 裡的影片副本會一起移除。只有按下存檔時，剪好的影片才會加進相簿；只有點選分享時，才會把報告交給你選擇的 App。錄影時，相機與麥克風只用來製作本機影片。自動剪輯會用影片的聲音找擊球，發球分析不使用聲音。照片選取器只提供你選取的影片。")
                    Text("剪完，先看一眼。").font(.title2.bold())
                    Text("自動剪輯可能漏掉或誤判回合，尤其是隔壁球場也在打球、現場很吵，或畫面看不清楚近端球員的時候。存檔前可以逐一播放，把誤判的回合拿掉。")
                    Text("看得見的，才提供建議。").font(.title2.bold())
                    Text("完整動作需包含準備、獎盃姿勢、快速向上伸展與隨揮。多人或不清楚的畫面略過。觸球時機是推估，2D 角度會受視角影響，誤差可能超過 ±10°。至少三次可讀動作才判定重複問題；後方角度略過膝角與肘角建議。不提供球速、落點、進球率或 NTRP 分級。")
                    Text("這是練習輔助，不能取代現場教練或醫療建議。請在無痛、舒適的範圍練習。")
                    Link("隱私權政策與支援", destination: URL(string: "https://dexterdotbuzz.github.io/AI-serve-feedback/")!)
                    Link("Rate My Tennis 原始專案", destination: URL(string: "https://github.com/dukesky/rate-my-tennis-skill")!)
                    Text("開源授權").font(.title2.bold())
                    Text(licenses).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }.frame(maxWidth: 720).padding(24).frame(maxWidth: .infinity)
            }.background(CourtStyle.background)
                .navigationTitle("隱私與分析方法").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }.tint(CourtStyle.accent).preferredColorScheme(.dark)
    }
    private var licenses: String {
        guard let url = Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt"), let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "Rate My Tennis © 2026 contributors (MIT). Apple sample code © 2023 Apple Inc. (MIT)."
        }
        return text
    }
}
