import SwiftUI

struct ServeReferenceSelection: Identifiable {
    let index: Int
    let stage: ServeStage

    var id: Int { index }
}

private enum ServeReferenceAthlete: String, CaseIterable, Identifiable {
    case pegula, rufin

    var id: String { rawValue }
    var name: String { self == .pegula ? "Jessica Pegula" : "Guillaume Rufin" }
    var camera: String { self == .pegula ? "高位斜側" : "斜後方" }
    var author: String { self == .pegula ? "Oleg Yunakov" : "Brendan Dennis" }
    var credit: String {
        switch self {
        case .pegula: return "2026 美網實拍。已剪輯、靜音、轉為 MP4 並擷取階段影格。"
        case .rufin: return "2013 澳網連拍。已擷取三張階段影格。"
        }
    }
    var source: URL {
        switch self {
        case .pegula: return URL(string: "https://commons.wikimedia.org/wiki/File:Jessica_Pegula_(2026_US_Open).webm")!
        case .rufin: return URL(string: "https://commons.wikimedia.org/wiki/File:2013_Australian_Open_-_Guillaume_Rufin.gif")!
        }
    }

    var video: URL? { Bundle.main.url(forResource: "reference-\(rawValue)", withExtension: "mp4") }

    func image(for stage: ServeStage) -> UIImage? {
        guard let url = Bundle.main.url(forResource: "reference-\(rawValue)-\(stage.rawValue)", withExtension: "jpg") else { return nil }
        return UIImage(contentsOfFile: url.path)
    }
}

struct ServeReferenceView: View {
    let selection: ServeReferenceSelection
    let coaching: ReportCoaching
    let folder: URL
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var stage: ServeStage
    @State private var athlete = ServeReferenceAthlete.pegula
    @State private var replay: ReportReplay?

    init(selection: ServeReferenceSelection, coaching: ReportCoaching, folder: URL) {
        self.selection = selection
        self.coaching = coaching
        self.folder = folder
        _stage = State(initialValue: selection.stage)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if dynamicTypeSize.isAccessibilitySize {
                        athletePicker.pickerStyle(.menu)
                    } else {
                        athletePicker.pickerStyle(.segmented)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("動作階段", selection: $stage) {
                            ForEach(ServeStage.allCases) { value in Text(value.title).tag(value) }
                        }
                        .pickerStyle(.menu)
                        .accessibilityIdentifier("referenceStage")
                        Text(instruction).font(.subheadline.weight(.semibold))
                        frames
                        if let video = athlete.video {
                            Button {
                                replay = ReportReplay(url: video, segment: nil, title: "\(athlete.name) 發球示範")
                            } label: {
                                Label("播放選手示範", systemImage: "play.fill").frame(minHeight: 32)
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("playAthleteReference")
                        }
                    }.courtCard()
                    credits
                }
                .frame(maxWidth: 660)
                .padding(18)
                .frame(maxWidth: .infinity)
            }
            .background(CourtStyle.background)
            .navigationTitle("第 \(selection.index + 1) 球 · 真人對照")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
            .sheet(item: $replay) { ReportReplayView(replay: $0) }
        }
    }

    private var athletePicker: some View {
        Picker("參考選手", selection: $athlete) {
            ForEach(ServeReferenceAthlete.allCases) { player in Text(player.name).tag(player) }
        }
        .accessibilityIdentifier("referenceAthlete")
    }

    private var frames: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        let report = coaching.report
        return layout {
            framePanel("你的動作", camera: "\(report.hand.title)持拍 · \(report.cameraAngle.title)") {
                ReportEvidenceFrame(evidence: coaching.evidence(for: stage, at: selection.index),
                                    folder: folder, hand: report.hand, stage: stage, height: 220)
            }
            framePanel(athlete.name, camera: "右手持拍 · \(athlete.camera)") {
                if let image = athlete.image(for: stage) {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                        .accessibilityLabel("\(athlete.name)的\(stage.title)影格")
                        .accessibilityIdentifier("reference-\(athlete.rawValue)-\(stage.rawValue)")
                } else if athlete == .rufin && stage == .ready {
                    Text("Rufin 的連拍從蓄力開始。準備動作可切換到 Pegula。")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("示範影格無法讀取").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func framePanel<Content: View>(_ title: String, camera: String,
                                           @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline.bold())
            Text(camera).font(.caption).foregroundStyle(.secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var credits: some View {
        DisclosureGroup("素材來源與授權") {
            VStack(alignment: .leading, spacing: 8) {
                Text("拍攝者 · \(athlete.author)")
                Text(athlete.credit)
                Link("Wikimedia Commons 原檔", destination: athlete.source)
                Link("CC BY-SA 4.0", destination: URL(string: "https://creativecommons.org/licenses/by-sa/4.0/")!)
                Link("取用 App 內的素材", destination: URL(string: "https://github.com/dexterdotbuzz/AI-serve-feedback/tree/main/Resources/AthleteReferences")!)
            }.font(.footnote).padding(.top, 8)
        }.font(.subheadline)
    }

    private var instruction: String {
        switch stage {
        case .ready: return "先站穩，放鬆肩膀與握拍手，再開始拋球。"
        case .trophy: return "讓拋球手朝上，膝蓋自然微彎，接著順勢向上伸。"
        case .reach: return "拋穩後往上揮，讓持拍手和球拍舒服地延伸。"
        case .finish: return "讓球拍順勢帶過身體，落地後站穩。"
        }
    }
}
