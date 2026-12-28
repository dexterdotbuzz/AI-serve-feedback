import AVKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

enum CourtStyle {
    static let background = Color(red: 0.035, green: 0.085, blue: 0.075)
    static let card = Color(red: 0.075, green: 0.14, blue: 0.12)
    static let accent = Color(red: 0.80, green: 0.96, blue: 0.32)
}

struct ServeScopeView: View {
    private enum Page { case cut, serve }

    @StateObject var store: CoachStore
    @StateObject private var edits: EditStore
    @StateObject private var videoImport = VideoImport()
    @Environment(\.scenePhase) private var scenePhase
    @State private var page = Page.cut
    @State private var openEdits: [UUID] = []
    @State private var photos = false
    @State private var files = false
    @State private var camera = false
    @State private var about = false
    @State private var history = false
    @State private var deleteTarget: SessionReport?

    init() {
        #if DEBUG
        _store = StateObject(wrappedValue: AcceptanceFixtures.makeStore())
        _edits = StateObject(wrappedValue: AcceptanceFixtures.makeEditStore())
        #else
        _store = StateObject(wrappedValue: CoachStore())
        _edits = StateObject(wrappedValue: EditStore())
        #endif
    }

    var body: some View {
        NavigationStack(path: $openEdits) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("--uitesting") {
                        Text("驗收測試資料・非真實分析結果").font(.caption).foregroundStyle(.orange).accessibilityIdentifier("fixtureNotice")
                    }
                    #endif
                    switch page {
                    case .cut: CutPage(store: edits, videoImport: videoImport, open: openEdit)
                    case .serve: serveContent
                    }
                }
                .frame(maxWidth: 720)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .background(CourtStyle.background)
            .navigationBarHidden(true)
            .navigationDestination(for: UUID.self) { EditScreen(id: $0, store: edits) }
            .onChange(of: scenePhase) { if $0 == .background { store.cancel() } }
            // Keeps what scrolls by from running into the clock.
            .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 0).background(CourtStyle.background) }
            .safeAreaInset(edge: .bottom) { navigation }
            .sheet(isPresented: $photos) {
                VideoLibraryPicker(onCancel: { photos = false }) { result in
                    photos = false
                    switch result {
                    case .success(let url): store.analyze(url, removeSource: true)
                    case .failure(let error): store.error = error.localizedDescription
                    }
                }
            }
            .fileImporter(isPresented: $files, allowedContentTypes: [.movie]) { result in
                switch result {
                case .success(let url): store.analyze(url)
                case .failure(let error):
                    if (error as NSError).code != NSUserCancelledError { store.error = error.localizedDescription }
                }
            }
            // Apple recommends the full screen for the camera. A sheet can be swiped away in the middle of a recording, which loses it without a question,
            // and the system writes its small picture only after that.
            .fullScreenCover(isPresented: $camera, onDismiss: TemporaryVideos.clearCamera) {
                CameraRecorder { url in
                    camera = false
                    if let url { store.analyze(url, removeSource: true) }
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: $about) { AboutView() }
            .sheet(item: $store.selectedReport) { report in
                ReportView(report: report, store: store) { history = false }
            }
            .alert("請再試一次", isPresented: Binding(get: { store.error != nil && store.selectedReport == nil }, set: { if !$0 { store.error = nil } })) {
                Button("知道了", role: .cancel) { store.error = nil }
            } message: { Text(store.error ?? "") }
            .confirmationDialog("刪除這次練習與影片？", isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }), titleVisibility: .visible) {
                Button("刪除裝置上的練習資料", role: .destructive) {
                    if let report = deleteTarget { store.delete(report) }
                    deleteTarget = nil
                }
            } message: { Text("影片、證據畫面與分析報告都會從這台裝置移除。") }
        }
        .alert("請再試一次", isPresented: Binding(get: { edits.error != nil }, set: { if !$0 { edits.error = nil } })) {
            Button("知道了", role: .cancel) { edits.error = nil }
        } message: { Text(edits.error ?? "") }
        .tint(CourtStyle.accent)
        .preferredColorScheme(.dark)
    }

    /// A video that has just come in opens by itself, unless the user went elsewhere in the meantime.
    private func openEdit(_ id: UUID) {
        if page == .cut, openEdits.isEmpty { openEdits = [id] }
    }

    private var header: some View {
        HStack(alignment: .center) {
            HStack(spacing: 10) {
                Image(systemName: "tennisball.fill").font(.title).foregroundStyle(CourtStyle.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text("SERVESCOPE").font(.system(.headline, design: .rounded).weight(.black)).tracking(2)
                    Text("你的隨身網球練習室").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button { about = true } label: { Image(systemName: "info.circle").font(.title2).frame(width: 44, height: 44) }
                .accessibilityLabel("隱私與分析方法")
                .accessibilityIdentifier("about")
        }
    }

    private var serveContent: some View {
        VStack(alignment: .leading, spacing: 24) {
            Picker("發球分析", selection: $history) {
                Text("新的分析").tag(false)
                Text("練習紀錄").tag(true)
            }.pickerStyle(.segmented).accessibilityIdentifier("servePages")
            if history { historyContent }
            else if store.isAnalyzing { analysisProgress }
            else { startContent }
        }
    }

    private var startContent: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 14) {
                Label("APPLE VISION · 裝置內分析", systemImage: "lock.shield").font(.caption.weight(.semibold)).foregroundStyle(CourtStyle.accent)
                Text("看懂每一次\n向上的力量。")
                    .font(.system(size: 36, weight: .bold, design: .rounded)).minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
                Text("帶上一段發球影片。從準備到隨揮，\n用自己的動作畫面，找到下一步。")
                    .font(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                courtIllustration.frame(height: 112).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 16) {
                Label("先確認你的拍攝設定", systemImage: "slider.horizontal.3").font(.headline)
                VStack(alignment: .leading, spacing: 8) {
                    Text("持拍手").font(.subheadline).foregroundStyle(.secondary)
                    Picker("持拍手", selection: $store.hand) {
                        ForEach(RacketHand.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented).accessibilityIdentifier("hand")
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("拍攝角度").font(.subheadline).foregroundStyle(.secondary)
                    Picker("拍攝角度", selection: $store.angle) {
                        ForEach(CameraAngle.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented).accessibilityIdentifier("angle")
                    Text(store.angle == .side ? "側面較適合觀察膝蓋蓄力與手臂伸展。" : "後方可看伸展高度；膝角、肘角建議會略過。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button { photos = true } label: {
                    Label("選擇發球影片", systemImage: "photo.on.rectangle.angled").frame(maxWidth: .infinity).padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent).foregroundStyle(CourtStyle.background).font(.headline)
                .accessibilityIdentifier("importPhotos")
                HStack(spacing: 12) {
                    Button { files = true } label: { Label("從檔案匯入", systemImage: "folder").frame(maxWidth: .infinity).padding(.vertical, 5) }
                        .accessibilityIdentifier("importFiles")
                    Button { openCamera() } label: { Label("錄製發球", systemImage: "video").frame(maxWidth: .infinity).padding(.vertical, 5) }
                        .accessibilityIdentifier("record")
                }.buttonStyle(.bordered).font(.subheadline)
            }.courtCard()
            VStack(alignment: .leading, spacing: 16) {
                Text("讓每一個判斷，都有畫面。").font(.headline)
                guidance("viewfinder", "全身與球拍入鏡", "固定手機，一次只拍一位球員。")
                guidance("figure.tennis", "8–10 次自然發球", "橫向拍攝、60 fps 佳，影片最長 3 分鐘。")
                guidance("film.stack", "逐段回看，再調整", "四階段骨架畫面、慢速回放與帶次數的練習。")
            }
            Text("影片留在裝置上，無需帳號。單機位分析是近似觀察；不量測球速、落點或正式分級。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var courtIllustration: some View {
        GeometryReader { proxy in
            ZStack {
                RoundedRectangle(cornerRadius: 18).fill(CourtStyle.card)
                Path { p in
                    let w = proxy.size.width, h = proxy.size.height
                    p.addRect(CGRect(x: 24, y: 16, width: w - 48, height: h - 32))
                    p.move(to: CGPoint(x: w / 2, y: 16)); p.addLine(to: CGPoint(x: w / 2, y: h - 16))
                    p.move(to: CGPoint(x: 24, y: h / 2)); p.addLine(to: CGPoint(x: w - 24, y: h / 2))
                    p.addRect(CGRect(x: 42, y: 36, width: w - 84, height: h - 72))
                }.stroke(.white.opacity(0.18), lineWidth: 1)
                HStack {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("01 / SERVE LAB").font(.caption2.monospaced()).tracking(2).foregroundStyle(CourtStyle.accent)
                        Text("先看見，再進步。").font(.title3.weight(.semibold))
                    }
                    Spacer()
                    Image(systemName: "figure.tennis").font(.system(size: 60, weight: .light)).foregroundStyle(CourtStyle.accent)
                }.padding(24)
            }
        }
    }

    private var analysisProgress: some View {
        VStack(alignment: .leading, spacing: 24) {
            Image(systemName: "figure.tennis").font(.system(size: 64)).foregroundStyle(CourtStyle.accent)
            Text("正在逐格讀懂\n你的發球。").font(.largeTitle.bold())
            Text("尋找完整動作，再整理可回看的證據。影片越長，等待時間越久；離開 App 會取消分析。")
                .foregroundStyle(.secondary)
            ProgressView(value: store.progress).tint(CourtStyle.accent).accessibilityIdentifier("analysisProgress")
            Text("\(Int(store.progress * 100))% · \(store.hand.title)持拍 · \(store.angle.title)").font(.subheadline.monospacedDigit())
            Button("取消分析", role: .cancel) { store.cancel() }.buttonStyle(.bordered).accessibilityIdentifier("cancelAnalysis")
        }.courtCard()
    }

    private var historyContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("每一次練習，\n都有跡可循。").font(.largeTitle.bold())
            Text("相同持拍手、角度與至少三次發球，才比對伸展高度。請維持相近的拍攝距離。")
                .font(.subheadline).foregroundStyle(.secondary)
            if store.reports.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "clock.arrow.circlepath").font(.largeTitle).foregroundStyle(CourtStyle.accent)
                    Text("你的第一份紀錄，從一段影片開始。").multilineTextAlignment(.center)
                    Button("開始分析") { history = false }.buttonStyle(.borderedProminent).foregroundStyle(CourtStyle.background)
                }.frame(maxWidth: .infinity).courtCard().accessibilityIdentifier("emptyHistory")
            }
            ForEach(store.reports) { report in
                HStack {
                    Button { store.selectedReport = report } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(report.date.formatted(date: .abbreviated, time: .shortened)).font(.headline)
                            Text("\(report.serves.count) 次可讀發球 · \(report.hand.title) · \(report.cameraAngle.title)")
                                .font(.subheadline).foregroundStyle(.secondary)
                            Text(report.qualityTitle).font(.caption).foregroundStyle(CourtStyle.accent)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.plain)
                    Button(role: .destructive) { deleteTarget = report } label: { Image(systemName: "trash").frame(width: 44, height: 44) }
                        .accessibilityLabel("刪除這次練習")
                }.courtCard()
            }
        }
    }

    private var navigation: some View {
        HStack(spacing: 12) {
            tab(.cut, "自動剪輯", "scissors").accessibilityIdentifier("cutTab")
            tab(.serve, "發球分析", "figure.tennis").accessibilityIdentifier("analysisTab")
        }.font(.subheadline.weight(.semibold)).padding(.horizontal, 24).background(CourtStyle.card)
            // Like the system's own tab bars, it keeps its height when the text is very large.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func tab(_ target: Page, _ title: String, _ icon: String) -> some View {
        Button { page = target } label: { Label(title, systemImage: icon).frame(maxWidth: .infinity).padding(.vertical, 14) }
            .foregroundStyle(page == target ? CourtStyle.accent : Color.secondary)
            .accessibilityAddTraits(page == target ? .isSelected : [])
    }

    private func guidance(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.title3).foregroundStyle(CourtStyle.accent).frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func openCamera() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { store.error = AnalysisError.noCamera.localizedDescription; return }
        Task {
            let status = AVCaptureDevice.authorizationStatus(for: .video)
            var allowed = status == .authorized
            if status == .notDetermined { allowed = await AVCaptureDevice.requestAccess(for: .video) }
            if allowed { camera = true }
            else { store.error = AnalysisError.permission.localizedDescription }
        }
    }
}

extension View {
    func courtCard() -> some View { padding(20).background(CourtStyle.card, in: RoundedRectangle(cornerRadius: 22)) }
}

struct VideoLibraryPicker: UIViewControllerRepresentable {
    let onCancel: () -> Void
    let onResult: (Result<URL, Error>) -> Void
    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .videos
        config.selectionLimit = 1
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onResult, onCancel: onCancel) }
    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onResult: (Result<URL, Error>) -> Void
        let onCancel: () -> Void
        init(_ onResult: @escaping (Result<URL, Error>) -> Void, onCancel: @escaping () -> Void) {
            self.onResult = onResult
            self.onCancel = onCancel
        }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard let result = results.first else { onCancel(); return }
            // A provider's URL lives only inside this callback. Copy before it returns.
            result.itemProvider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, error in
                do {
                    guard let url else { throw error ?? AnalysisError.unreadable }
                    let copy = TemporaryVideos.file(type: url.pathExtension)
                    try FileManager.default.copyItem(at: url, to: copy)
                    DispatchQueue.main.async { self.onResult(.success(copy)) }
                } catch { DispatchQueue.main.async { self.onResult(.failure(error)) } }
            }
        }
    }
}

struct CameraRecorder: UIViewControllerRepresentable {
    let completion: (URL?) -> Void
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraDevice = .rear
        picker.mediaTypes = [UTType.movie.identifier]
        picker.cameraCaptureMode = .video
        picker.videoQuality = .typeHigh
        picker.videoMaximumDuration = 180
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(completion) }
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let completion: (URL?) -> Void
        init(_ completion: @escaping (URL?) -> Void) { self.completion = completion }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { completion(nil) }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            completion((info[.mediaURL] as? URL).map(TemporaryVideos.takeOver))
        }
    }
}
