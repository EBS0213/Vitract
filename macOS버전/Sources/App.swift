import SwiftUI
import AppKit

/// Colors follow the red projector icon drawn in build_app.py.
private enum Theme {
    static let accent = Color(red: 0.84, green: 0.11, blue: 0.15)
    static let gradient = LinearGradient(colors: [Color(red: 0.93, green: 0.20, blue: 0.20), Color(red: 0.80, green: 0.07, blue: 0.11)],
                                         startPoint: .top, endPoint: .bottom)
    static let ink = Color(red: 0.15, green: 0.11, blue: 0.11)
    static let muted = Color(red: 0.45, green: 0.39, blue: 0.39)
    static let canvas = Color(red: 0.98, green: 0.96, blue: 0.955)
    static let line = Color.black.opacity(0.08)
    static let success = Color(red: 0.13, green: 0.55, blue: 0.30)
    static let warning = Color(red: 0.80, green: 0.42, blue: 0.02)
}

@main
struct VideoSaverApp: App {
    @StateObject private var model = DownloadModel()
    var body: some Scene {
        WindowGroup("Vitract") {
            MainView(model: model)
                .frame(minWidth: 760, minHeight: 660)
                .preferredColorScheme(.light)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in model.cancel() }
        }
        .defaultSize(width: 880, height: 800)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("영상") {
                Button("링크 붙여넣기") { model.pasteLink() }.keyboardShortcut("v", modifiers: [.command, .shift])
                Button("영상 확인") { model.inspect() }.keyboardShortcut(.return, modifiers: .command).disabled(model.isBusy)
                Divider()
                Button("영상 저장") { model.download() }.keyboardShortcut("s", modifiers: .command).disabled(!model.canDownload)
                Button("스크립트 저장") { model.saveScript() }.keyboardShortcut("s", modifiers: [.command, .shift]).disabled(!model.canDownload)
                Divider()
                Button("저장 폴더 열기") { model.openOutputDirectory() }.keyboardShortcut("o", modifiers: [.command, .shift])
            }
        }
    }
}

struct MainView: View {
    @ObservedObject var model: DownloadModel
    @StateObject private var ui = OverlayState()
    @FocusState private var linkFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                linkBar
                videoCard
                HStack(spacing: 16) {
                    videoSaveCard
                    scriptSaveCard
                }
                folderCard
                if model.isBusy || model.stage == "completed" || model.stage == "cancelled" || model.errorText != nil {
                    statusCard
                }
                Text("본인 소유이거나 허가받은 영상만 저장하세요. 비공개·유료·라이브 영상은 지원하지 않습니다.")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 32).padding(.top, 32).padding(.bottom, 24)
            .frame(maxWidth: 980)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.canvas)
        .foregroundStyle(Theme.ink)
        .tint(Theme.accent)
        .onAppear { linkFocused = true }
        .sheet(isPresented: $ui.showLog) { logSheet }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 44, height: 44)
                .accessibilityHidden(true)
            Text("Vitract").font(.system(size: 22, weight: .bold))
            Spacer()
            Button { ui.showLog = true } label: { Label("작업 기록", systemImage: "list.bullet.rectangle") }
                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.muted)
        }
    }

    private var linkBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: "link").foregroundStyle(Theme.muted)
                TextField("YouTube · Instagram · Threads · X · Facebook 링크", text: $model.urlText)
                    .textFieldStyle(.plain).font(.system(size: 14))
                    .focused($linkFocused).onSubmit { if !model.isBusy { model.inspect() } }
                    .accessibilityLabel("영상 게시물 주소")
                    .disabled(model.isBusy)
                Button { model.pasteLink() } label: { Image(systemName: "doc.on.clipboard") }
                    .buttonStyle(.plain).foregroundStyle(Theme.accent).help("클립보드에서 붙여넣기")
                    .accessibilityLabel("링크 붙여넣기").disabled(model.isBusy)
            }
            .padding(.horizontal, 14).frame(height: 46)
            .background(.white, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(linkFocused ? Theme.accent.opacity(0.55) : Theme.line))
            Button { model.inspect() } label: {
                HStack(spacing: 7) {
                    if model.stage == "inspecting" { ProgressView().controlSize(.small).tint(.white) }
                    Text(model.stage == "inspecting" ? "확인 중" : "영상 확인")
                }.font(.system(size: 14, weight: .semibold)).frame(width: 112, height: 46)
            }
            .buttonStyle(FilledButton())
            .disabled(model.isBusy || model.urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private var videoCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 18) {
                thumbnail
                if let video = model.metadata {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(video.title).font(.system(size: 16, weight: .semibold)).lineLimit(3).textSelection(.enabled)
                        Text(video.uploader).font(.system(size: 12)).foregroundStyle(Theme.muted)
                    }
                } else {
                    Text("링크를 넣고 영상 확인을 눌러 주세요").font(.system(size: 14)).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
            }
            if model.postVideoCount > 1, model.metadata != nil {
                HStack {
                    Text("게시물 영상 \(model.postVideoIndex)/\(model.postVideoCount)")
                    ForEach(1...model.postVideoCount, id: \.self) { index in
                        Button("영상 \(index)") { model.selectPostVideo(index) }
                            .disabled(model.isBusy || index == model.postVideoIndex)
                    }
                }.font(.system(size: 12))
            }
        }.modifier(Card())
    }

    private var thumbnail: some View {
        ZStack(alignment: .bottomTrailing) {
            AsyncImage(url: model.metadata?.thumbnailURL) { image in image.resizable().scaledToFill() } placeholder: {
                ZStack {
                    Theme.accent.opacity(0.07)
                    Image(systemName: "play.rectangle").font(.system(size: 30)).foregroundStyle(Theme.accent.opacity(0.6))
                }
            }
            .frame(width: 178, height: 100).clipShape(RoundedRectangle(cornerRadius: 10))
            if let seconds = model.metadata?.duration, seconds.isFinite, seconds > 0 {
                Text(durationLabel(seconds)).font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(.white).padding(7)
            }
        }
    }

    private var videoSaveCard: some View {
        SaveCard(title: "영상", format: "MP4", icon: "film", option: "화질",
                 selected: model.metadata == nil ? "–" : qualityLabel(model.selectedHeight),
                 action: "영상 저장", enabled: model.canDownload, save: model.download) {
            Picker("화질", selection: $model.selectedHeight) {
                ForEach(model.metadata?.heights ?? [], id: \.self) { Text(qualityLabel($0)).tag($0) }
            }
        }
    }

    private var scriptSaveCard: some View {
        SaveCard(title: "스크립트", format: "TXT", icon: "text.alignleft", option: "방식",
                 selected: model.metadata == nil ? "–" : scriptLabel(model.scriptSource),
                 action: "스크립트 저장", enabled: model.canDownload, save: model.saveScript) {
            Picker("방식", selection: $model.scriptSource) {
                if !model.captions.isEmpty {
                    Section("자막") {
                        ForEach(model.captions) { Text(scriptLabel(.caption($0.id))).tag(ScriptSource.caption($0.id)) }
                    }
                }
                Section("음성 인식") {
                    ForEach(speechLanguages) { Text(scriptLabel(.speech($0.id))).tag(ScriptSource.speech($0.id)) }
                }
            }
        }
    }

    private var folderCard: some View {
        HStack(spacing: 16) {
            Image(systemName: "folder.fill").font(.system(size: 26)).foregroundStyle(.white)
                .frame(width: 58, height: 58).background(Theme.gradient, in: RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 3) {
                Text("저장 폴더").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.accent)
                Text(model.outputDirectory.lastPathComponent).font(.system(size: 18, weight: .bold)).lineLimit(1).truncationMode(.middle)
                Text((model.outputDirectory.path as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                    .help(model.outputDirectory.path)
            }
            Spacer(minLength: 12)
            Button("열기") { model.openOutputDirectory() }.buttonStyle(OutlineButton())
            Button("폴더 변경") { model.chooseDirectory() }.buttonStyle(OutlineButton(prominent: true)).disabled(model.isBusy)
        }
        .padding(16)
        .background(Theme.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.accent.opacity(0.45), lineWidth: 1.5))
    }

    private var statusCard: some View {
        let look: (icon: String, color: Color) = model.errorText != nil ? ("exclamationmark.triangle.fill", Theme.warning)
            : model.stage == "completed" ? ("checkmark.circle.fill", Theme.success)
            : model.stage == "cancelled" ? ("xmark.circle.fill", Theme.muted) : ("arrow.down.circle.fill", Theme.accent)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: look.icon).foregroundStyle(look.color)
                Text(model.statusText).font(.system(size: 13, weight: .semibold))
                Spacer()
                if model.isBusy { Button("취소") { model.cancel() }.buttonStyle(OutlineButton()) }
                if model.stage == "completed" { Button("Finder에서 보기") { model.revealOutput() }.buttonStyle(OutlineButton()) }
            }
            if model.isBusy {
                if model.stage == "inspecting" || model.stage == "transcribing" { ProgressView().progressViewStyle(.linear) }
                else { ProgressView(value: model.progress).progressViewStyle(.linear) }
            }
            if let detail = model.errorText ?? (model.detailText.isEmpty ? nil : model.detailText) {
                Text(detail).font(.system(size: 12)).foregroundStyle(Theme.muted).textSelection(.enabled)
            }
        }.modifier(Card())
    }

    private var logSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("작업 기록").font(.title2.bold())
                Spacer()
                Button("닫기") { ui.showLog = false }.keyboardShortcut(.escape, modifiers: [])
            }
            ScrollView {
                Text(model.logText.isEmpty ? "아직 작업 기록이 없습니다." : model.logText)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }.padding(12).background(Theme.canvas).clipShape(RoundedRectangle(cornerRadius: 10))
        }.padding(24).frame(width: 720, height: 450)
    }

    private func durationLabel(_ seconds: Double) -> String {
        let total = Int(seconds)
        return total >= 3600 ? String(format: "%d:%02d:%02d", total / 3600, (total / 60) % 60, total % 60) : String(format: "%d:%02d", total / 60, total % 60)
    }

    private func qualityLabel(_ height: Int) -> String {
        switch height { case 0: return "원본 화질"; case 2160: return "2160p · 4K"; case 1440: return "1440p · QHD"; case 1080: return "1080p · Full HD"; case 720: return "720p · HD"; default: return "\(height)p" }
    }

    private func scriptLabel(_ source: ScriptSource) -> String {
        switch source {
        case .caption(let id):
            guard let track = model.captions.first(where: { $0.id == id }) else { return "자막" }
            let language = Locale(identifier: "ko").localizedString(forIdentifier: track.language) ?? track.language
            return (track.automatic ? "자동 자막 · " : "제작자 자막 · ") + language
        case .speech(let id): return "음성 인식 · " + (speechLanguages.first { $0.id == id }?.label ?? "")
        }
    }
}

/// One layout for both outputs, so the video and script controls always share position and size.
private struct SaveCard<Options: View>: View {
    let title: String
    let format: String
    let icon: String
    let option: String
    let selected: String
    let action: String
    let enabled: Bool
    let save: () -> Void
    @ViewBuilder let options: Options

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(Theme.accent).frame(width: 20)
                Text(title).font(.system(size: 15, weight: .bold))
                Spacer()
                Text(format).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
            }
            Menu { options.pickerStyle(.inline).labelsHidden() } label: {
                HStack(spacing: 8) {
                    Text(option).foregroundStyle(Theme.muted)
                    Text(selected).fontWeight(.medium).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.muted)
                }
                .font(.system(size: 13)).padding(.horizontal, 12).frame(height: 38)
                .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line))
                .contentShape(RoundedRectangle(cornerRadius: 9))
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .disabled(!enabled).accessibilityLabel("\(option), \(selected)")
            Button(action: save) {
                Label(action, systemImage: "arrow.down.to.line").font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity).frame(height: 46)
            }.buttonStyle(FilledButton()).disabled(!enabled)
        }
        .frame(maxWidth: .infinity)
        .modifier(Card())
    }
}

private struct Card: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(.white, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.line))
    }
}

private struct FilledButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(isEnabled ? Color.white : Theme.muted.opacity(0.8))
            .background(isEnabled ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.ink.opacity(0.08)), in: RoundedRectangle(cornerRadius: 11))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 11))
    }
}

private struct OutlineButton: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold))
            .foregroundStyle(prominent ? Color.white : Theme.accent)
            .padding(.horizontal, 14).frame(height: 34)
            .background(prominent ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Color.white), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.accent.opacity(prominent ? 0 : 0.35)))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
            .contentShape(RoundedRectangle(cornerRadius: 9))
    }
}

private final class OverlayState: ObservableObject {
    @Published var showLog = false
}
