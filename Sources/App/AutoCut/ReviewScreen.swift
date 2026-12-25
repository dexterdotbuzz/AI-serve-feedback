import SwiftUI

/// Preview, take out wrong rallies, save.
struct ReviewScreen: View {
    let edit: Edit
    @ObservedObject var store: EditStore
    let cutAgain: () -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = ReviewModel()
    @State private var removal: Edit?
    @State private var isAskingToCutAgain = false

    var body: some View {
        content
            // Whoever leaves could delete the video while it is being read.
            .navigationBarBackButtonHidden(model.isSaving)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button { if edit.removed.isEmpty { cutAgain() } else { isAskingToCutAgain = true } } label: { Label("重新剪輯", systemImage: "arrow.clockwise") }
                        Button(role: .destructive) { removal = edit } label: { Label("刪除這筆剪輯", systemImage: "trash") }
                    } label: { Label("更多", systemImage: "ellipsis.circle") }
                    .disabled(model.isSaving)
                    .accessibilityIdentifier("editMenu")
                    .removalDialog($removal, store: store) { dismiss() }
                    .confirmationDialog("要從頭再剪一次嗎？", isPresented: $isAskingToCutAgain, titleVisibility: .visible) {
                        Button("從頭再剪", role: .destructive, action: cutAgain)
                    } message: { Text("移除的 \(edit.removed.count) 個回合會放回來。") }
                }
            }
            .task { await model.open(edit, in: store) }
            .onDisappear { model.screen.pageDisappeared() }
    }

    @ViewBuilder private var content: some View {
        if edit.report?.rallies.isEmpty ?? true {
            Notice(icon: "tennisball", title: "沒有找到回合", detail: "擊球聲可能太小，或這支影片裡沒有打球。")
        } else if let problem = model.problem {
            Notice(icon: "exclamationmark.triangle", title: "影片打不開", detail: problem)
        } else {
            GeometryReader { space in
                let isWide = space.size.width > space.size.height && space.size.width > 600
                let layout = isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    Stage(edit: edit, store: store, model: model, screen: model.screen, room: stageRoom(in: space.size, isWide: isWide))
                        .frame(width: isWide ? space.size.width * 0.52 : nil)
                    RallyList(edit: edit, store: store, model: model, screen: model.screen)
                        .safeAreaInset(edge: .bottom, spacing: 0) { if isWide { saveBar } }
                }
                .frame(maxWidth: isWide ? .infinity : 760)
                .frame(maxWidth: .infinity)
                .safeAreaInset(edge: .bottom, spacing: 0) { if !isWide { saveBar } }
            }
        }
    }

    private var saveBar: some View { SaveBar(edit: edit, store: store, model: model) }

    /// How large the picture may get, so that the list always keeps a good part of the screen.
    private func stageRoom(in space: CGSize, isWide: Bool) -> CGSize {
        isWide ? CGSize(width: space.width * 0.52 - 32, height: max(120, space.height - 170)) : CGSize(width: min(space.width, 760) - 32, height: space.height * 0.38)
    }
}

private struct Notice: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.largeTitle).foregroundStyle(CourtStyle.accent)
            Text(title).font(.title3.weight(.semibold))
            Text(detail).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(32)
        .accessibilityElement(children: .combine)
    }
}

/// The picture with everything that steers it.
private struct Stage: View {
    let edit: Edit
    let store: EditStore
    @ObservedObject var model: ReviewModel
    @ObservedObject var screen: MontagePlayer
    let room: CGSize

    var body: some View {
        VStack(spacing: 10) {
            Picker("版本", selection: Binding(get: { model.version }, set: { model.show($0) })) {
                ForEach(ReviewModel.Version.allCases, id: \.self) { Text("\($0.name) \(model.length($0).clock)").tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("cutVersion")

            picture
            if let montage = screen.montage, !montage.parts.isEmpty {
                MontageTimeline(montage: montage, rallies: edit.kept, clock: screen.clock, seek: screen.seek)
            }
            nowPlaying
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        // The controls around the list stop growing earlier than the list, or nothing would be left of it.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var picture: some View {
        Button(action: screen.toggle) {
            PlayerSurface(player: screen.player)
                .frame(maxWidth: .infinity)
                .frame(height: min(room.height, room.width / CGFloat(screen.montage?.shape ?? 1)))
                .background(.black)
                .overlay {
                    if !screen.isPlaying, !screen.isEmpty {
                        Image(systemName: "play.fill").font(.title).foregroundStyle(.white)
                            .frame(width: 64, height: 64)
                            .background(.black.opacity(0.5), in: Circle())
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(screen.isPlaying ? "暫停" : "播放")
        .accessibilityIdentifier("playCut")
        .overlay(alignment: .topTrailing) {
            if !screen.isEmpty {
                Button(action: screen.watchFullScreen) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("全螢幕播放")
            }
        }
    }

    private var nowPlaying: some View {
        HStack {
            if let id = screen.currentPart?.rally, let rally = edit.kept.first(where: { $0.id == id }) {
                Text("第 \(id) 回合").font(.headline)
                Text("\(rally.shots.count) 拍").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button("移除這回合") { Task { await model.toggle(id, of: edit, in: store) } }.font(.subheadline.weight(.medium))
            } else {
                Text(edit.kept.isEmpty ? "所有回合都移除了" : " ").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
            }
        }
        .monospacedDigit()
        .frame(minHeight: 36)
        .disabled(model.isSaving)
    }
}

private struct RallyList: View {
    let edit: Edit
    let store: EditStore
    @ObservedObject var model: ReviewModel
    @ObservedObject var screen: MontagePlayer

    var body: some View {
        let rallies = model.listed(edit)
        let longest = rallies.map(\.duration).max() ?? 1
        List {
            introduction(rallies.count)
            Group {
                ForEach(rallies) { rally in
                    RallyRow(
                        rally: rally, used: model.stretch(of: rally), longest: longest, isRemoved: edit.removed.contains(rally.id),
                        current: screen.currentPart.flatMap { $0.rally == rally.id ? $0 : nil }, clock: screen.clock,
                        play: { screen.play(rally: rally.id) }, toggle: { Task { await model.toggle(rally.id, of: edit, in: store) } }
                    )
                }
            }
            .disabled(model.isSaving)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .accessibilityIdentifier("rallies")
    }

    private func introduction(_ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if edit.report?.usedPicture == false {
                Text("\(Image(systemName: "exclamationmark.triangle")) 看不清楚近端的球員，這支只用聲音判斷，請多檢查。").foregroundStyle(.orange)
            }
            Text(model.version == .all ? "\(edit.kept.count) 個回合，白線是你擊球的時刻" : "拍數最多的 \(count) 個回合，每個最多取最後 20 秒")
                .foregroundStyle(.secondary)
        }
        .font(.footnote)
        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 6, trailing: 16))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}

private struct RallyRow: View {
    let rally: Rally
    let used: ClosedRange<Double>?
    let longest: Double
    let isRemoved: Bool
    /// Set while this rally is on screen.
    let current: Montage.Part?
    let clock: MontagePlayer.Clock
    let play: () -> Void
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: play) {
                HStack(spacing: 12) {
                    Text("\(rally.id)")
                        .font(.system(.body, design: .rounded).weight(.semibold))
                        .foregroundStyle(current == nil ? Color.secondary : CourtStyle.accent)
                        .frame(minWidth: 26, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 5) {
                        if let current { PlayingRallyStrip(rally: rally, part: current, longest: longest, clock: clock) } else { RallyStrip(rally: rally, used: used, longest: longest) }
                        facts
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(!isRemoved)
            .accessibilityLabel("第 \(rally.id) 回合，\(rally.shots.count) 拍，\(rally.duration.spoken)" + (isRemoved ? "，已移除" : rally.isUncertain ? "，請確認" : ""))
            .accessibilityHint("播放")
            .accessibilityIdentifier("rally-\(rally.id)")
            Button(isRemoved ? "放回" : "移除", action: toggle)
                .font(.subheadline.weight(.medium))
                .buttonStyle(.borderless)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityIdentifier("toggleRally-\(rally.id)")
        }
        .monospacedDigit()
        .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
        .listRowBackground(current == nil ? Color.clear : CourtStyle.accent.opacity(0.1))
        .listRowSeparatorTint(.white.opacity(0.12))
    }

    private var facts: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { factList }
            VStack(alignment: .leading, spacing: 2) { factList }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder private var factList: some View {
        if isRemoved { Text("已移除") }
        Text("\(rally.shots.count) 拍").fontWeight(.semibold).foregroundStyle(isRemoved ? Color.secondary : Color.primary)
        Text(rally.duration.spoken)
        Text("原片 \(rally.start.clock)")
        if rally.isUncertain, !isRemoved { Text("請確認").fontWeight(.semibold).foregroundStyle(.orange) }
    }
}

private struct SaveBar: View {
    let edit: Edit
    let store: EditStore
    @ObservedObject var model: ReviewModel

    var body: some View {
        VStack(spacing: 8) {
            if let fraction = model.saving {
                HStack(spacing: 16) {
                    ProgressView(value: fraction) { Text("正在存檔 \(fraction.formatted(.percent.precision(.fractionLength(0))))").font(.headline).monospacedDigit() }
                    Button("取消", action: model.cancelSaving).font(.body).buttonStyle(.bordered)
                }
                .frame(minHeight: 50)
            } else if edit.isSaved {
                Label("已存到相簿", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(CourtStyle.accent).frame(minHeight: 50)
                    .accessibilityIdentifier("cutSaved")
            } else {
                Button { model.startSaving(edit, in: store) } label: {
                    Label("存到相簿", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity).padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent).foregroundStyle(CourtStyle.background).font(.headline)
                .disabled(edit.kept.isEmpty || model.montages.isEmpty)
                .accessibilityIdentifier("saveCut")
            }
            if let problem = model.saveProblem {
                Text(problem.text).foregroundStyle(.orange)
                if problem == .noAccess, let settings = URL(string: UIApplication.openSettingsURLString) { Link("打開設定", destination: settings) }
            } else {
                Text(note).foregroundStyle(.secondary)
            }
        }
        .font(.footnote)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 560)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(CourtStyle.card)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var note: String {
        guard edit.isSaved, !model.isSaving else { return "會存兩支：全部回合 \(model.length(.all).clock) 和精華 \(model.length(.highlight).clock)" }
        return "兩支都在「照片」的最下面。App 裡還留著原片副本\(store.video(of: edit).fileSizeText.map { "（\($0)）" } ?? "")，用不到時可以從右上角刪除。"
    }
}
