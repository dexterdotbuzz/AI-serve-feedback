import AVKit
import SwiftUI

struct ReportView: View {
    private enum Page: String, CaseIterable {
        case summary = "今日重點"
        case stages = "六姿勢對照"
        case practice = "練習與回測"
    }

    let report: SessionReport
    @ObservedObject var store: CoachStore
    var prepareRetest: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var page = Page.summary
    @State private var stage = ServeStage.reach
    @State private var shot = 0
    @State private var showSkeleton = true
    @State private var replay: ReportReplay?
    @State private var share: ShareFile?

    private var coaching: ReportCoaching { ReportCoaching(report: report) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("報告內容", selection: $page) {
                    ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("reportPages")
                .padding(.horizontal, 18).padding(.vertical, 10)
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        switch page {
                        case .summary: summary
                        case .stages: stages
                        case .practice: practice
                        }
                    }
                    .frame(maxWidth: 660)
                    .padding(18)
                    .frame(maxWidth: .infinity)
                }
                .id(page)
                .accessibilityIdentifier("reportContent")
            }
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
            .onAppear {
                stage = coaching.focusStage
                shot = coaching.focusIndex ?? 0
            }
            .sheet(item: $replay) { ReportReplayView(replay: $0) }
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
        VStack(alignment: .leading, spacing: 16) {
            Text("\(report.hand.title)持拍 · \(report.cameraAngle.title) · \(report.serves.count) 次可讀發球")
                .font(.subheadline).foregroundStyle(.secondary)
            Text(report.qualityTitle)
                .font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("reportQuality")
            Text(coaching.headline)
                .font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            if let focus = coaching.focus {
                Text(coaching.evidenceStatus)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(report.hasRepeatableEvidence ? CourtStyle.accent : .orange)
                Text(focus.visualObservation)
            } else if report.serves.isEmpty {
                Text("固定手機，讓手腳和球拍完整入鏡，一次拍一位球員，連續錄 8–10 球。")
            } else if report.hasRepeatableEvidence {
                Text("這次沒有明顯重複的調整重點。先維持平順的發球節奏。")
            } else {
                Text("這次的影像還不足以指出固定問題。先用示範找出順暢的上揮與隨揮。")
            }
            if !report.serves.isEmpty {
                cue(coaching.cue)
                if let index = coaching.focusIndex {
                    comparison(coaching.focusStage, at: index)
                }
            }
            Button {
                if report.serves.isEmpty { beginRetest() } else { page = .practice }
            } label: {
                Label(report.serves.isEmpty ? "回到拍攝設定" : "開始這組練習",
                      systemImage: report.serves.isEmpty ? "viewfinder" : "arrow.right")
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(CourtStyle.background)
            .accessibilityIdentifier("startReportPractice")
            Button {
                stage = coaching.focusStage
                shot = coaching.focusIndex ?? 0
                page = .stages
            } label: {
                Label("看六個姿勢", systemImage: "rectangle.split.2x1").frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.bordered)
            technicalDetails
        }
    }

    private var stages: some View {
        VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: dynamicTypeSize.isAccessibilitySize ? 2 : 3), spacing: 7) {
                ForEach(ServeStage.allCases) { item in
                    Button {
                        stage = item
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item == .drive ? "下沉與蹬伸" : item.title).font(.subheadline.weight(.semibold))
                            Text(item.frameIndex == nil || report.serves.isEmpty ? "教學" : "可回看")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 7)
                        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                        .background(CourtStyle.card, in: RoundedRectangle(cornerRadius: 10))
                        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(item == stage ? CourtStyle.accent : .clear) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(item == stage ? .isSelected : [])
                    .accessibilityIdentifier("stage-\(item.id)")
                }
            }
            let headingLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 8))
            headingLayout {
                Text(stage.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if stage.frameIndex != nil && !report.serves.isEmpty {
                    Picker("球次", selection: $shot) {
                        ForEach(report.serves.indices, id: \.self) { index in
                            Text("第 \(index + 1) 球").tag(index)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("reportShot")
                }
            }
            comparison(stage, at: shot)
            if let evidence = coaching.evidence(for: stage, at: shot) {
                if evidence.imageName != nil { Toggle("顯示骨架", isOn: $showSkeleton).font(.subheadline) }
                if let url = replayURL {
                    Button {
                        replay = ReportReplay(url: url, time: evidence.frame.presentationTime)
                    } label: { Label("從這格慢放原片", systemImage: "play.circle") }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("replayEvidence")
                }
            } else if let url = replayURL {
                Button {
                    let time = report.serves.indices.contains(shot) ? report.serves[shot].ready.presentationTime : .zero
                    replay = ReportReplay(url: url, time: time)
                } label: { Label("慢放原片找這個動作", systemImage: "play.circle") }
                .buttonStyle(.bordered)
            }
            let tips = coaching.tips(for: stage, at: shot)
            if tips.isEmpty {
                Text(stage.frameIndex == nil ? "這個階段提供動作教學，尚無自動定位。" :
                     report.serves.isEmpty ? "本次沒有偵測到可回看的發球。" : "這一格可用來回看，本次未評定這個動作。")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(tips) { tip in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(coaching.evidenceStatus).font(.caption.weight(.semibold))
                        Text(tip.visualObservation)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("這個姿勢怎麼做").font(.headline)
                Text(stage.instruction(for: report.hand))
            }
            cue(stage.cue)
        }
    }

    private var practice: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(coaching.headline).font(.title.bold()).accessibilityAddTraits(.isHeader)
            if !report.serves.isEmpty {
                cue(coaching.cue)
                VStack(alignment: .leading, spacing: 8) {
                    Text("先練這一組").font(.headline)
                    Text(coaching.drill)
                }.frame(maxWidth: .infinity, alignment: .leading).courtCard()
            }
            Text("下次用同一個角度回拍").font(.title3.bold())
            Text(coaching.retest)
            if let previous = store.previous(for: report),
               let beforeIndex = previous.serves.firstIndex(where: { $0.confidence >= 0.7 }),
               let afterIndex = report.serves.firstIndex(where: { $0.confidence >= 0.7 }) {
                paired(
                    { evidencePanel(ReportCoaching(report: previous), coaching.focusStage, at: beforeIndex, label: "上次 · \(previous.date.formatted(date: .abbreviated, time: .omitted))") },
                    { evidencePanel(coaching, coaching.focusStage, at: afterIndex, label: "這次") }
                )
                Text("兩張圖呈現各次練習的一球。回看同一階段，也確認拍攝距離和角度相近。")
                    .font(.caption).foregroundStyle(.secondary)
                if let before = previous.medianReach, let after = report.medianReach {
                    DisclosureGroup("兩次練習的伸展高度") {
                        Text("手腕伸展高度中位數：\(before.formatted(.number.precision(.fractionLength(2)))) → \(after.formatted(.number.precision(.fractionLength(2)))) 倍髖肩距離。拍攝條件與辨識品質會影響數值。")
                            .font(.caption).foregroundStyle(.secondary).padding(.top, 5)
                    }.font(.subheadline)
                }
            } else {
                Text("兩次練習都累積至少 3 球較清楚的畫面後，這裡會並排顯示練習前後的影格。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Button(action: beginRetest) {
                Label("回到拍攝設定", systemImage: "viewfinder").frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(CourtStyle.background)
            .accessibilityIdentifier("reportRetest")
        }
    }

    private func cue(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("下一球口令").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(text).font(.title2.bold()).foregroundStyle(CourtStyle.accent)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CourtStyle.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private func paired<A: View, B: View>(@ViewBuilder _ left: () -> A, @ViewBuilder _ right: () -> B) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 9))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 9))
        return layout { left(); right() }
    }

    private func comparison(_ stage: ServeStage, at index: Int) -> some View {
        paired(
            { evidencePanel(coaching, stage, at: index, label: "你的畫面") },
            {
                mediaPanel(title: "側面教學示意", accent: CourtStyle.accent) {
                    TeachingPose(stage: stage, hand: report.hand)
                        .frame(height: 145)
                        .frame(maxWidth: .infinity)
                } caption: {
                    Text(report.cameraAngle == .rear ? "側面示意 · 你的影片為後方" : "一般動作示意 · \(report.hand.title)持拍")
                }
            }
        )
    }

    private func evidencePanel(_ model: ReportCoaching, _ stage: ServeStage, at index: Int, label: String) -> some View {
        let evidence = model.evidence(for: stage, at: index)
        let image = evidence?.imageName.flatMap {
            UIImage(contentsOfFile: store.folder(for: model.report).appendingPathComponent($0).path)
        }
        return mediaPanel(title: label, accent: .primary) {
            ZStack {
                if let evidence, let image {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
                        .overlay {
                            if showSkeleton { SkeletonOverlay(frame: evidence.frame, hand: model.report.hand) }
                        }
                        .accessibilityHidden(true)
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "film").font(.title3).accessibilityHidden(true)
                        Text(stage.frameIndex == nil ? "尚未自動定位" : "沒有可用的影格")
                            .font(.caption).multilineTextAlignment(.center)
                    }
                    .foregroundStyle(.secondary).padding(4)
                }
            }
            .frame(maxWidth: .infinity).frame(height: 145)
        } caption: {
            if let evidence {
                Text("第 \(index + 1) 球 · \(evidence.frame.time.formatted(.number.precision(.fractionLength(2)))) 秒")
            } else {
                Text(stage.frameIndex == nil ? "可慢放原片查看" : "等待清楚的發球畫面")
            }
        }
    }

    private func mediaPanel<Media: View, Caption: View>(title: String, accent: Color,
        @ViewBuilder media: () -> Media, @ViewBuilder caption: () -> Caption
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(accent)
            media().background(CourtStyle.background, in: RoundedRectangle(cornerRadius: 8))
            caption().font(.caption).foregroundStyle(.secondary)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CourtStyle.card, in: RoundedRectangle(cornerRadius: 12))
    }

    private var technicalDetails: some View {
        DisclosureGroup("技術資料與拍攝品質") {
            VStack(alignment: .leading, spacing: 9) {
                Text("關鍵關節可讀 \(Int(report.coverage * 100))% · \(report.analyzedFrames) 個影格")
                if let reach = report.medianReach { Text("手腕伸展高度 · \(reach.formatted(.number.precision(.fractionLength(2)))) 倍髖肩距離") }
                if let elbow = report.medianElbow { Text("推估觸球肘角 · 約 \(elbow.formatted(.number.precision(.fractionLength(0))))°") }
                if let knee = report.medianKnee { Text("獎盃姿勢膝角 · 約 \(knee.formatted(.number.precision(.fractionLength(0))))°") }
                if let spread = report.reachSpread { Text("伸展高度標準差 · \(spread.formatted(.number.precision(.fractionLength(2))))") }
                Text("2D 角度誤差可能超過 ±10°。")
                ForEach(report.tips) { tip in Text(tip.observation) }
                ForEach(report.limitations, id: \.self) { Text($0) }
                Link("發球教學檢查點 · Rate My Tennis", destination: URL(string: "https://github.com/dukesky/rate-my-tennis-skill")!)
            }.font(.footnote).foregroundStyle(.secondary).padding(.top, 8)
        }.font(.subheadline)
    }

    private var replayURL: URL? {
        guard let url = store.videoURL(for: report), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    private func beginRetest() {
        store.hand = report.hand
        store.angle = report.cameraAngle
        prepareRetest()
        dismiss()
    }
}

private struct ReportReplay: Identifiable {
    let id = UUID()
    let url: URL
    let time: CMTime
}

private struct ReportReplayView: View {
    let replay: ReportReplay
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?

    var body: some View {
        NavigationStack {
            VStack {
                if let player {
                    VideoPlayer(player: player)
                    HStack {
                        ForEach([Float(0.25), 0.5, 1], id: \.self) { rate in
                            Button("\(rate.formatted())×") { player.playImmediately(atRate: rate) }
                                .buttonStyle(.bordered)
                                .accessibilityLabel("以 \(rate.formatted()) 倍速度播放")
                        }
                        Button("暫停") { player.pause() }.buttonStyle(.bordered)
                    }.padding()
                }
            }
            .background(CourtStyle.background)
            .navigationTitle("原片回放")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
            .onAppear {
                let player = AVPlayer(url: replay.url)
                player.seek(to: replay.time, toleranceBefore: .zero, toleranceAfter: .zero)
                self.player = player
            }
            .onDisappear { player?.pause(); player = nil }
        }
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
        .guide{max-width:180px}summary{cursor:pointer}p:empty{display:none}
        :target{outline:2px solid #ccf552;outline-offset:4px}
        @media(max-width:370px){.pair{grid-template-columns:1fr}}
        @media print{body{background:white;color:black}section{background:#eee}h2,a,strong{color:#213b21}}
        </style></head><body><header><h1>ServeScope 發球教練報告</h1>
        """
        html += "<p>\(report.date.formatted()) · \(report.hand.title)持拍 · \(report.cameraAngle.title) · \(report.serves.count) 次可讀發球</p><p>\(report.qualityTitle)</p></header>"
        html += "<section><h2>\(coaching.headline)</h2>"
        if let focus = coaching.focus {
            html += "<p>\(coaching.evidenceStatus) · \(focus.visualObservation)</p><p>\(links(for: focus, coaching: coaching))</p>"
        }
        if !report.serves.isEmpty { html += "<p><strong>下一球口令 · \(coaching.cue)</strong></p>" }
        html += "</section><h2>六姿勢對照</h2>"

        for stage in ServeStage.allCases {
            html += "<section><h3>\(stage.title)</h3><p>\(stage.instruction(for: report.hand))</p><p><strong>\(stage.cue)</strong></p>"
            let featured = stage == coaching.focusStage ? coaching.focusIndex : report.serves.indices.first
            html += "<div class='pair'>"
            if let featured, let evidence = coaching.evidence(for: stage, at: featured) {
                html += try evidenceFigure(stage, index: featured, evidence: evidence, hand: report.hand, folder: folder)
            } else {
                html += "<p>\(stage.frameIndex == nil ? "教學階段 · 尚無自動定位" : "本次沒有可回看的影格")</p>"
            }
            let pose = TeachingPose(stage: stage, hand: report.hand)
                .frame(width: 180, height: 170).background(CourtStyle.background)
            if let png = ImageRenderer(content: pose).uiImage?.pngData() {
                html += "<figure class='guide'><figcaption>側面教學示意 · \(report.hand.title)持拍</figcaption><img alt='\(stage.title)教學圖' src='data:image/png;base64,\(png.base64EncodedString())'></figure>"
            }
            html += "</div>"
            for tip in report.tips where tip.stage == stage {
                html += "<p>\(coaching.evidenceStatus) · \(tip.visualObservation)</p><p>\(links(for: tip, coaching: coaching))</p>"
            }
            if stage.frameIndex != nil {
                let cited = Set(report.tips.filter { $0.stage == stage }.flatMap { coaching.shotIndices(for: $0) })
                for index in report.serves.indices where index != featured {
                    guard let evidence = coaching.evidence(for: stage, at: index) else { continue }
                    html += "<details id='\(anchor(stage, index))'\(cited.contains(index) ? " open" : "")><summary>第 \(index + 1) 球 · \(timestamp(evidence.frame))</summary>"
                    html += try evidenceFigure(stage, index: index, evidence: evidence, hand: report.hand, folder: folder, includeAnchor: false)
                    html += "</details>"
                }
            }
            html += "</section>"
        }

        html += "<section><h2>練習與回測</h2>"
        if !report.serves.isEmpty { html += "<p>\(coaching.drill)</p>" }
        html += "<p>\(coaching.retest)</p></section>"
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
        hand: RacketHand, folder: URL, includeAnchor: Bool = true
    ) throws -> String {
        let id = includeAnchor ? " id='\(anchor(stage, index))'" : ""
        let caption = "你的畫面 · 第 \(index + 1) 球 · \(timestamp(evidence.frame))"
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
                    Text("ServeScope 使用 Apple Vision 在 iPhone 或 iPad 內辨識人體關節，結合 Rate My Tennis 的發球檢查點、證據規則與帶次數的練習建議。")
                    Text("你的資料，由你掌握。").font(.title2.bold())
                    Text("沒有註冊、追蹤器、廣告或分析伺服器。影片、骨架與報告只保存在這台裝置的 App 私有空間，並排除雲端備份。你可以在練習紀錄刪除；只有點選分享時，才會把報告交給你選擇的 App。錄影時，相機與麥克風只用來製作本機影片；分析不使用聲音。照片選取器只提供你選取的影片。")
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
