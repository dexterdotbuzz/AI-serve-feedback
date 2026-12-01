import AVKit
import SwiftUI

struct ReportView: View {
    let report: SessionReport
    @ObservedObject var store: CoachStore
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var share: ShareFile?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("練習報告", systemImage: "checkmark.seal").font(.caption.weight(.semibold)).foregroundStyle(CourtStyle.accent)
                        Text(report.qualityTitle).font(.title.bold()).accessibilityIdentifier("reportQuality")
                        Text("\(report.hand.title)持拍 · \(report.cameraAngle.title) · \(Int(report.duration)) 秒影片")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    HStack(alignment: .top) {
                        metric("可讀發球", "\(report.serves.count)", "次完整動作")
                        Spacer()
                        metric("關鍵關節可讀", "\(Int(report.coverage * 100))%", "\(report.analyzedFrames) 個影格")
                    }.courtCard()
                    if let player {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("慢下來，看清楚。").font(.headline)
                            VideoPlayer(player: player).frame(minHeight: 210).clipShape(RoundedRectangle(cornerRadius: 14))
                            HStack {
                                ForEach([Float(0.25), 0.5, 1], id: \.self) { rate in
                                    Button("\(rate.formatted())×") { player.playImmediately(atRate: rate) }
                                        .buttonStyle(.bordered).accessibilityLabel("以 \(rate.formatted()) 倍速度播放")
                                }
                                Spacer()
                                Button { player.pause() } label: { Image(systemName: "pause.fill").frame(width: 44, height: 44) }.accessibilityLabel("暫停影片")
                            }
                        }
                    }
                    if report.serves.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Label("這次先調整拍攝方式", systemImage: "viewfinder").font(.headline)
                            Text("尚未找到具備準備、獎盃姿勢、向上伸展與隨揮的完整動作。舉手或不清楚的影格不會計為發球。")
                            Text("請固定手機、讓手腳完整入鏡，選好持拍手，再錄一段連續的自然發球。")
                        }.courtCard()
                    } else {
                        evidenceSection
                        VStack(alignment: .leading, spacing: 14) {
                            Text("可觀測的動作數據").font(.headline)
                            Text("以下是影像平面的近似值。至少三次證據較完整時，以這些片段統計；不足時只列初步觀察，不轉換為能力分數。")
                                .font(.caption).foregroundStyle(.secondary)
                            if let reach = report.medianReach { metricRow("手腕伸展高度", "\(reach.formatted(.number.precision(.fractionLength(2)))) 倍髖肩距離") }
                            if let elbow = report.medianElbow { metricRow("推估觸球肘角", "約 \(Int(elbow.rounded()))°") }
                            if let knee = report.medianKnee { metricRow("獎盃姿勢膝角", "約 \(Int(knee.rounded()))°") }
                            if let spread = report.reachSpread { metricRow("伸展高度標準差", spread.formatted(.number.precision(.fractionLength(2)))) }
                            Text("角度誤差可能超過 ±10°。伸展高度以髖為 0、肩高約為 1；先看畫面再解讀數字。")
                                .font(.caption).foregroundStyle(.secondary)
                        }.courtCard()
                        if let previous = store.previous(for: report), let before = previous.medianReach, let after = report.medianReach {
                            VStack(alignment: .leading, spacing: 8) {
                                Label("與上次相同角度練習比對", systemImage: "arrow.left.arrow.right").font(.headline)
                                Text("伸展高度中位數：\(before.formatted(.number.precision(.fractionLength(2)))) → \(after.formatted(.number.precision(.fractionLength(2))))")
                                Text("\(previous.date.formatted(date: .abbreviated, time: .omitted)) 的紀錄。拍攝距離或姿勢辨識變化都會影響數值，變高不等同打得更好。")
                                    .font(.caption).foregroundStyle(.secondary)
                            }.courtCard()
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            Label("保留下來的好動作", systemImage: "sparkles").font(.headline).foregroundStyle(CourtStyle.accent)
                            Text(report.strength)
                        }.courtCard()
                        if report.tips.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("這次，先練穩節奏。").font(.headline)
                                Text("沒有足夠證據列出需要修正的固定問題。這不代表動作完美；可以回看四個階段，或請教練一起確認。")
                                Text("練習：獎盃姿勢停 1 秒，再輕鬆向上伸展；做 2 組、每組 8 次影子發球。")
                            }.courtCard()
                        }
                        ForEach(report.tips) { tip in
                            VStack(alignment: .leading, spacing: 12) {
                                Text(tip.title).font(.title3.bold())
                                Text(tip.observation)
                                Text(tip.reason).font(.subheadline).foregroundStyle(.secondary)
                                Label(tip.cue, systemImage: "quote.bubble").font(.headline).foregroundStyle(CourtStyle.accent)
                                Text(tip.drill).font(.subheadline)
                                let positions = report.serves.enumerated().filter { tip.serveIDs.contains($0.element.id) }.map { "第 \($0.offset + 1) 球" }
                                Text("畫面依據：" + positions.joined(separator: "、")).font(.caption).foregroundStyle(.secondary)
                            }.courtCard()
                        }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Text("這份報告的邊界").font(.headline)
                        ForEach(report.limitations, id: \.self) { Text("• " + $0).font(.footnote).foregroundStyle(.secondary) }
                        Text("整合 Rate My Tennis 的發球檢查點與證據規則；由 Apple Vision 產生 2D 骨架。這是練習輔助，不能取代現場教練或醫療建議。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button {
                        do { share = ShareFile(url: try ReportExporter.export(report, folder: store.folder(for: report))) }
                        catch { store.error = error.localizedDescription }
                    } label: { Label("分享包含畫面的報告", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity).padding(.vertical, 8) }
                        .buttonStyle(.bordered).accessibilityIdentifier("exportReport")
                }.frame(maxWidth: 720).padding(24).frame(maxWidth: .infinity)
            }.background(CourtStyle.background)
                .navigationTitle("發球分析").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() }.accessibilityIdentifier("closeReport") } }
                .onAppear { if let url = store.videoURL(for: report) { player = AVPlayer(url: url) } }
                .onDisappear { player?.pause(); player = nil }
                .sheet(item: $share) { file in
                    ShareSheet(url: file.url).onDisappear { try? TemporaryReportFiles.remove(file.url) }
                }
                .alert("無法匯出報告", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
                    Button("知道了", role: .cancel) { store.error = nil }
                } message: { Text(store.error ?? "") }
        }.tint(CourtStyle.accent).preferredColorScheme(.dark)
    }

    private var evidenceSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("你的動作，就是判斷依據。").font(.title3.bold())
            Text("綠色是可見骨架，橘色是持拍手。點選階段可定位原影片；請先確認推估時機與關節位置。")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(Array(report.serves.enumerated()), id: \.element.id) { index, serve in
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("第 \(index + 1) 球").font(.headline)
                        Spacer()
                        Text(serve.confidence >= 0.7 ? "證據較完整" : "證據有限・請回看").font(.caption).foregroundStyle(.secondary)
                    }
                    // Two columns stay legible on phones; each phase opens the original video instant.
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        ForEach(Array(serve.phases.enumerated()), id: \.offset) { phase, frame in
                            Button {
                                player?.pause()
                                player?.seek(to: frame.presentationTime, toleranceBefore: .zero, toleranceAfter: .zero)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    if phase < serve.imageNames.count,
                                       let image = UIImage(contentsOfFile: store.folder(for: report).appendingPathComponent(serve.imageNames[phase]).path) {
                                        Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
                                            .overlay { SkeletonOverlay(frame: frame, hand: report.hand) }
                                            .clipShape(RoundedRectangle(cornerRadius: 10))
                                    }
                                    Text(ServeEvidence.phaseTitles[phase]).font(.subheadline.weight(.semibold))
                                    Text("\(frame.time.formatted(.number.precision(.fractionLength(2)))) 秒").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }.buttonStyle(.plain)
                        }
                    }
                }.courtCard()
            }
        }
    }
    private func metric(_ label: String, _ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(.largeTitle, design: .rounded).bold()).foregroundStyle(CourtStyle.accent)
            Text(unit).font(.caption).foregroundStyle(.secondary)
        }
    }
    private func metricRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.subheadline)
            Spacer()
            Text(value).font(.subheadline.monospacedDigit()).foregroundStyle(CourtStyle.accent)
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

enum ReportExporter {
    static func export(_ report: SessionReport, folder: URL) throws -> URL {
        var html = "<!doctype html><html lang='zh-Hant'><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'><title>ServeScope 發球報告</title><style>body{font:17px/1.7 system-ui;max-width:900px;margin:40px auto;padding:20px;background:#0a1915;color:#edf1e8}h1,h2{color:#ccf552}img{width:100%;border-radius:12px}.phases{display:grid;grid-template-columns:1fr 1fr;gap:16px}section{padding:20px;margin:20px 0;background:#14281f;border-radius:16px}small{color:#abb8b0}@media print{body{background:white;color:black}section{background:#eee}h1,h2{color:#213b21}}</style><h1>ServeScope 發球報告</h1>"
        html += "<p>\(report.date.formatted()) · \(report.hand.title) · \(report.cameraAngle.title)</p><h2>\(report.serves.count) 次可讀發球</h2><p>\(report.qualityTitle)</p>"
        for (i, serve) in report.serves.enumerated() {
            html += "<section><h2>第 \(i + 1) 球</h2><div class='phases'>"
            for (phase, name) in serve.imageNames.enumerated() where phase < serve.phases.count {
                guard let image = UIImage(contentsOfFile: folder.appendingPathComponent(name).path) else { throw AnalysisError.unreadable }
                let frame = serve.phases[phase]
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                format.opaque = true
                let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
                let annotated = renderer.image { render in
                    image.draw(at: .zero)
                    for (a, b) in Skeleton.bones {
                        guard let p = frame.joints[a], let q = frame.joints[b], p.confidence >= 0.5, q.confidence >= 0.5 else { continue }
                        let path = UIBezierPath()
                        path.move(to: CGPoint(x: p.x * image.size.width, y: (1 - p.y) * image.size.height))
                        path.addLine(to: CGPoint(x: q.x * image.size.width, y: (1 - q.y) * image.size.height))
                        (a == report.hand.joint("Wrist") || a == report.hand.joint("Elbow") ? UIColor.orange : UIColor.green).setStroke()
                        path.lineWidth = max(2, image.size.width / 250)
                        path.stroke()
                    }
                }
                guard let data = annotated.jpegData(compressionQuality: 0.85) else { throw AnalysisError.unreadable }
                html += "<div><img alt='\(ServeEvidence.phaseTitles[phase])骨架畫面' src='data:image/jpeg;base64,\(data.base64EncodedString())'><p>\(ServeEvidence.phaseTitles[phase]) · \(String(format: "%.2f", frame.time)) 秒</p></div>"
            }
            html += "</div></section>"
        }
        html += "<h2>保留下來的動作</h2><p>\(report.strength)</p>"
        for tip in report.tips {
            html += "<section><h2>\(tip.title)</h2><p>\(tip.observation)</p><p>\(tip.reason)</p><strong>\(tip.cue)</strong><p>\(tip.drill)</p></section>"
        }
        html += "<h2>判讀限制</h2>" + report.limitations.map { "<p>\($0)</p>" }.joined()
        html += "<small>Rate My Tennis (MIT) 發球檢查點 + Apple Vision 2D 骨架。練習輔助，不取代現場教練或醫療建議。ServeScope \(report.methodVersion)</small></html>"
        let url = TemporaryReportFiles.url(for: report.id)
        try Data(html.utf8).write(to: url, options: .atomic)
        return url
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
