import SwiftUI
@preconcurrency import Translation
import AVFAudio

private enum CallSheet: String, Identifiable {
    case interpretation, quality
    var id: String { rawValue }
}

struct PendingDialView: View {
    @Bindable var store: CloudStore
    let pending: PendingDial
    @Environment(\.palette) private var p
    var body: some View {
      GeometryReader { geometry in
       ScrollView {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "person").font(.system(size: 36, weight: .light))
                .frame(width: 112, height: 112).background(p.card, in: Circle())
            Text(store.displayName(pending.peer)).font(.largeTitle.weight(.semibold)).multilineTextAlignment(.center)
            if store.displayName(pending.peer) != pending.peer { Text(pending.peer).font(.title3).foregroundStyle(p.subtle) }
            PhoneLocationLabel(number: pending.peer)
            ProgressView().tint(p.tint)
            Text(pending.phase).font(.subheadline).foregroundStyle(p.tint).accessibilityIdentifier("dial.pending")
            Text("\(pending.route.gateway.name) · SIM \(pending.route.line.slotIndex + 1) · \(pending.route.line.caption)")
                .font(.caption).foregroundStyle(p.subtle).multilineTextAlignment(.center)
            Spacer()
        }.padding(24).frame(minHeight: geometry.size.height).frame(maxWidth: .infinity)
       }.scrollBounceBehavior(.basedOnSize)
      }.safeAreaInset(edge: .bottom, spacing: 0) {
            Button { store.cancelPendingDial() } label: {
                VStack(spacing: 8) {
                    Image(systemName: "phone.down.fill").font(.system(size: 28)).foregroundStyle(.white)
                        .frame(width: 76, height: 76).nativeCallSurface(tint: p.negative)
                    Text("取消呼叫").font(.subheadline).foregroundStyle(p.text)
                }.frame(maxWidth: .infinity)
            }.disabled(pending.cancellationRequested).accessibilityIdentifier("dial.cancelPending")
                .padding(.horizontal, 24).padding(.vertical, 12).background(p.background)
      }
            .background(p.background).foregroundStyle(p.text).interactiveDismissDisabled()
    }
}

struct ActiveCallView: View {
    @Bindable var store: CloudStore
    let initialCall: CallDTO
    @Environment(\.palette) private var appPalette
    private let p = Palette(bg: 0x263746, surface: 0x506474, field: 0x506474,
        ink: 0xffffff, sub: 0xe0e5ec, muted: 0xc0c8d2, accent: 0x64d2ff, green: 0x30d158, red: 0xff3b30)
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var sheet: CallSheet?
    @State private var keypadVisible = false
    @State private var confirmRecording = false
    @State private var controlling = false
    @State private var dtmfInput = ""
    @State private var dtmfTask: Task<Void, Never>?
    @State private var dtmfStatus = ""
    @State private var localConfig: TranslationSession.Configuration?
    @State private var remoteConfig: TranslationSession.Configuration?
    private var call: CallDTO { store.calls.first(where: { $0.id == initialCall.id }) ?? initialCall }
    private var early: Bool { ["dialing", "connecting"].contains(call.state) }
    private var stateLabel: String {
        switch call.state {
        case "incoming": "来电"
        case "dialing": "正在拨号"
        case "connecting": "正在连接"
        case "active": "通话中"
        case "held": "已保留"
        case "ending": "正在挂断"
        default: "通话已结束"
        }
    }
    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 24) {
                    if keypadVisible {
                        Spacer(minLength: 16)
                        Text(dtmfInput.isEmpty ? " " : dtmfInput)
                            .font(.system(size: 36, weight: .regular)).monospacedDigit()
                            .lineLimit(2).minimumScaleFactor(0.4).textSelection(.enabled)
                            .frame(maxWidth: .infinity, minHeight: 80).accessibilityIdentifier("call.dtmfInput")
                        PhoneKeypad(allowsPlus: false, keySize: min(88, max(64, geometry.size.width / 5)), onKey: sendDigit)
                        Text(dtmfStatus.isEmpty ? "输入按键以操作语音菜单" : dtmfStatus)
                            .font(.footnote).foregroundStyle(p.subtle)
                        Spacer(minLength: 16)
                    } else {
                        VStack(spacing: 8) {
                            if call.state == "active", let since = call.activeAt {
                                Text(Date(timeIntervalSince1970: since / 1000), style: .timer)
                                    .font(.title2.weight(.medium)).monospacedDigit().foregroundStyle(p.secondary)
                            } else { Text(stateLabel).font(.title3).foregroundStyle(p.secondary) }
                            Text(store.displayName(call.peer)).font(.largeTitle.weight(.semibold))
                                .multilineTextAlignment(.center).textSelection(.enabled)
                            if store.displayName(call.peer) != call.peer { Text(call.peer).font(.title3).foregroundStyle(p.subtle) }
                            PhoneLocationLabel(number: call.peer)
                            Text(lineCaption(store, gateway: call.gatewayId, line: call.actualLineId))
                                .font(.caption).foregroundStyle(p.subtle).multilineTextAlignment(.center)
                        }.padding(.top, 58).accessibilityIdentifier("call.state")
                        Spacer(minLength: 24)
                        if store.audio.interpreter.enabled {
                            transcript(title: "对方", source: store.audio.interpreter.remoteText,
                                translation: store.audio.interpreter.remoteTranslation, outgoing: false)
                            transcript(title: "我方", source: store.audio.interpreter.localText,
                                translation: store.audio.interpreter.localTranslation, outgoing: true)
                        }
                        VStack(spacing: 8) {
                            if early {
                                Label(store.audio.running ? "正在播放接通前语音" : "等待接通前语音", systemImage: "ear")
                                    .font(.subheadline).foregroundStyle(p.secondary).accessibilityIdentifier("call.earlyMedia")
                            }
                            if store.audio.recorder.recording, let started = store.audio.recorder.startedAt {
                                HStack(spacing: 8) {
                                    Circle().fill(p.negative).frame(width: 6, height: 6)
                                    if store.audio.running { Text("正在录音"); Text(started, style: .timer).monospacedDigit() }
                                    else { Text("录音等待音频恢复") }
                                }.font(.subheadline).foregroundStyle(p.negative)
                            } else if store.audio.recordingPending {
                                Text("录音已就绪，等待通话音频").font(.subheadline).foregroundStyle(p.secondary)
                            }
                            if let message = store.callInterfaceMessage { Text(message).font(.caption).foregroundStyle(p.secondary) }
                            Text(store.audio.status).font(.footnote).foregroundStyle(p.subtle).multilineTextAlignment(.center)
                            if let message = store.audio.recorder.message { Text(message).font(.caption).foregroundStyle(p.secondary) }
                        }
                        Spacer(minLength: 24)
                        if typeSize.isAccessibilitySize && call.state != "incoming" { callButtons }
                    }
                }.padding(.horizontal, 24).padding(.vertical, 12).frame(maxWidth: 540)
                    .frame(minHeight: max(0, geometry.size.height)).frame(maxWidth: .infinity)
            }.scrollBounceBehavior(.basedOnSize)
        }.background {
            LinearGradient(colors: [Color(hex: 0x155a88), Color(hex: 0x394a58), Color(hex: 0x423b35)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
        }.foregroundStyle(p.text).environment(\.palette, p).preferredColorScheme(.dark)
            .overlay(alignment: .topTrailing) {
                Menu {
                    Button("通话质量", systemImage: "waveform.path.ecg") { sheet = .quality }
                    if !store.audio.running && (early || call.state == "active") {
                        Button("重新连接音频", systemImage: "arrow.clockwise") { store.audio.reconnect() }
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.title3.weight(.semibold)).foregroundStyle(.white)
                        .frame(width: 44, height: 44).nativeCallSurface()
                }.accessibilityLabel("通话选项").accessibilityIdentifier("call.options")
                    .padding(.trailing, 20).padding(.top, 8)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Group {
                    if call.state == "incoming" {
                        HStack(spacing: 40) {
                            callControl("拒接", symbol: "phone.down.fill", color: p.negative, kind: "reject")
                            callControl("接听", symbol: "phone.fill", color: p.positive, kind: "answer")
                        }
                    } else if keypadVisible {
                        HStack {
                            Color.clear.frame(height: 76).frame(maxWidth: .infinity)
                            callControl("挂断", symbol: "phone.down.fill", color: p.negative, kind: "hangup")
                            Button("隐藏拨号键盘") { keypadVisible = false }.font(.subheadline)
                                .frame(maxWidth: .infinity, minHeight: 76).accessibilityIdentifier("call.hideKeypad")
                        }
                    } else if typeSize.isAccessibilitySize {
                        callControl("挂断", symbol: "phone.down.fill", color: p.negative, kind: "hangup")
                    } else { callButtons }
                }.padding(.horizontal, 32).padding(.vertical, 12)
                    .frame(maxWidth: 540).frame(maxWidth: .infinity)
            }
            .sheet(item: $sheet) { choice in
                NavigationStack {
                    Group {
                        switch choice {
                        case .interpretation: InterpretationView(audio: store.audio)
                        case .quality: CallQualityView(audio: store.audio)
                        }
                    }.toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { sheet = nil } } }
                }.environment(\.palette, appPalette).preferredColorScheme(appPalette.ink == 0xffffff ? .dark : .light)
                    .tint(.blue).presentationDetents([.large]).presentationDragIndicator(.visible)
            }
            .alert("开始通话录音", isPresented: $confirmRecording) {
                Button("开始录音") { store.audio.startRecording() }
                Button("取消", role: .cancel) {}
            } message: { Text("请先告知对方并取得同意。录音仅保存在此 iPhone，可在「我的 → 通话录音」回放或删除。") }
            .onChange(of: store.audio.interpreter.localPhrase?.id) { _, _ in
                guard store.audio.interpreter.localPhrase != nil else { localConfig = nil; return }
                if localConfig == nil { localConfig = .init(source: .init(identifier: "zh-Hans"), target: .init(identifier: "en")) } else { localConfig?.invalidate() }
            }
            .onChange(of: store.audio.interpreter.remotePhrase?.id) { _, _ in
                guard store.audio.interpreter.remotePhrase != nil else { remoteConfig = nil; return }
                if remoteConfig == nil { remoteConfig = .init(source: .init(identifier: "en"), target: .init(identifier: "zh-Hans")) } else { remoteConfig?.invalidate() }
            }
            .translationTask(localConfig) { session in
                guard let phrase = store.audio.interpreter.localPhrase else { return }
                do { let result = try await session.translate(phrase.text); store.audio.interpreter.translated(result.targetText, phrase: phrase) }
                catch { if !Task.isCancelled { store.audio.interpreter.message = "翻译暂不可用，请检查语言资源后重试" } }
            }
            .translationTask(remoteConfig) { session in
                guard let phrase = store.audio.interpreter.remotePhrase else { return }
                do { let result = try await session.translate(phrase.text); store.audio.interpreter.translated(result.targetText, phrase: phrase) }
                catch { if !Task.isCancelled { store.audio.interpreter.message = "翻译暂不可用，请检查语言资源后重试" } }
            }
    }
    private var callButtons: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24), count: typeSize.isAccessibilitySize ? 1 : 3), spacing: 20) {
            callAction(store.audio.speaker ? "扬声器已开" : "扬声器", symbol: "speaker.wave.2", selected: store.audio.speaker,
                enabled: early || call.state == "active") { store.audio.toggleSpeaker() }
            callAction("同声传译", symbol: "translate", selected: store.audio.interpreter.enabled,
                enabled: call.state == "active") { sheet = .interpretation }
            callAction(store.audio.muted ? "已静音" : "静音", symbol: store.audio.muted ? "mic.slash" : "mic", selected: store.audio.muted,
                enabled: call.state == "active") { store.audio.toggleMute() }
            callAction(store.audio.recordingSelected ? "停止录音" : "录音", symbol: store.audio.recordingSelected ? "stop.circle.fill" : "record.circle",
                selected: store.audio.recordingSelected, enabled: store.audio.canUseTools) {
                if store.audio.recordingSelected { store.audio.stopRecording() } else { confirmRecording = true }
            }
            if !typeSize.isAccessibilitySize {
                callControl("挂断", symbol: "phone.down.fill", color: p.negative, kind: "hangup")
            }
            callAction("键盘", symbol: "circle.grid.3x3", enabled: call.state == "active") { keypadVisible = true }
        }.nativeCallGroup()
    }
    private func transcript(title: String, source: String, translation: String, outgoing: Bool) -> some View {
        HStack {
            if outgoing { Spacer(minLength: 32) }
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.caption).foregroundStyle(p.subtle)
                Text(source.isEmpty ? "等待语音…" : source).font(.subheadline).foregroundStyle(p.secondary)
                if !translation.isEmpty {
                    Divider()
                    Text(translation).font(.title3).textSelection(.enabled)
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(p.input.opacity(0.6), in: RoundedRectangle(cornerRadius: 20))
            if !outgoing { Spacer(minLength: 32) }
        }
    }
    @ViewBuilder private func callActionLabel(_ title: String, symbol: String, selected: Bool = false) -> some View {
        if typeSize.isAccessibilitySize {
            HStack(spacing: 16) {
                Image(systemName: symbol).font(.system(size: 24)).frame(width: 32)
                Text(title).font(.body).frame(maxWidth: .infinity, alignment: .leading)
            }.padding(16).frame(minHeight: 76)
                .background(selected ? p.tint.opacity(0.16) : p.card, in: RoundedRectangle(cornerRadius: 16))
        } else {
            VStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 26, weight: .regular)).frame(width: 76, height: 76)
                    .nativeCallSurface(tint: selected ? p.text : nil).foregroundStyle(selected ? p.background : p.text)
                Text(title).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private func callAction(_ title: String, symbol: String, selected: Bool = false, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) { callActionLabel(title, symbol: symbol, selected: selected) }
            .foregroundStyle(selected ? p.tint : p.secondary).opacity(enabled ? 1 : 0.4)
            .buttonStyle(.plain).disabled(!enabled).accessibilityLabel(title).accessibilityValue(selected ? "已开启" : "未开启")
    }
    private func sendDigit(_ digit: String) {
        guard call.state == "active", dtmfInput.count < 128 else { return }
        dtmfInput += digit
        dtmfStatus = "正在提交按键"
        let previous = dtmfTask
        let target = call
        dtmfTask = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            let accepted = await store.controlCall(target, kind: "dtmf", digit: digit)
            dtmfStatus = accepted ? "按键请求已提交" : "按键未能提交，请重试"
        }
    }
    private func callControl(_ title: String, symbol: String, color: Color, kind: String) -> some View {
        Button {
            controlling = true
            Task { _ = await store.controlCall(call, kind: kind); controlling = false }
        } label: {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 28)).foregroundStyle(.white)
                    .frame(width: 76, height: 76).nativeCallSurface(tint: color)
                Text(title).font(.subheadline).foregroundStyle(p.text)
            }.frame(maxWidth: .infinity)
        }.buttonStyle(.plain).accessibilityLabel(title).disabled(controlling || ["ending", "ended"].contains(call.state)).accessibilityIdentifier("call.\(kind)")
    }
}
