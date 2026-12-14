import SwiftUI

private struct InterpretationScrollPosition: Equatable {
    let height: CGFloat
    let bottom: CGFloat
}

/// The live transcript owns the main surface; settings and typing do not displace it.
struct InterpretationView: View {
    @Bindable var audio: CloudAudioController
    var automaticallyStart = true
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settings = false
    @State private var composing = false
    @State private var followsLatest = true
    private var interpreter: CloudInterpreter { audio.interpreter }
    private var statusText: String {
        if let speech = audio.speechActivity { return speech }
        if interpreter.requesting { return "正在准备语音识别" }
        guard audio.canUseTools else { return "接通电话后可使用同传" }
        guard audio.running else { return audio.visibleIssue ?? audio.status }
        return interpreter.enabled ? "正在聆听 · 识别在此 iPhone 完成" : "同传已暂停"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("对方 · 英语").foregroundStyle(p.positive)
                Image(systemName: "arrow.left.arrow.right").accessibilityHidden(true)
                Text("我方 · 中文").foregroundStyle(p.tint)
                Spacer(minLength: 4)
            }.font(.subheadline).padding(.horizontal, 20).padding(.vertical, 12)
                .accessibilityIdentifier("interpretation.languages")
            transcript
        }.frame(maxWidth: 620).frame(maxWidth: .infinity)
            .background { ClearGlassBackdrop() }.foregroundStyle(p.text)
            .navigationTitle("同声传译").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { settings = true } label: {
                        Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
                    }.accessibilityLabel("同传设置").accessibilityIdentifier("interpretation.settings")
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { controls }
            .sheet(isPresented: $settings) { settingsSheet }
            .sheet(isPresented: $composing, onDismiss: { interpreter.setManualInput(false) }) {
                InterpretationComposer(audio: audio, allowsPreviewSeed: !automaticallyStart).environment(\.palette, p)
            }
            .task {
                if automaticallyStart && audio.canUseTools && !interpreter.enabled { await audio.startInterpretation() }
            }
            .onChange(of: interpreter.voiceEnabled) { _, enabled in if !enabled { audio.cancelSpeech() } }
            .onChange(of: audio.toolsRevision) { _, _ in composing = false; settings = false }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 16) {
                    if interpreter.turns.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 28)).foregroundStyle(p.tint)
                            Text(interpreter.enabled ? "等对方说话，也可以说中文" : "中英文双向翻译").font(.headline)
                            Text("双方的原文与译文会按顺序显示在这里").font(.subheadline).foregroundStyle(p.subtle)
                        }.multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, 48)
                            .accessibilityIdentifier("interpretation.empty")
                    }
                    ForEach(interpreter.turns) { turn in
                        InterpretationBubble(turn: turn, audio: audio)
                    }
                    draft(interpreter.remoteDraft, remote: true)
                    draft(interpreter.localDraft, remote: false)
                    Color.clear.frame(height: 1).id("latest")
                }.padding(.horizontal, 16).padding(.vertical, 12)
            }.accessibilityIdentifier("interpretation.transcript")
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .defaultScrollAnchor(followsLatest ? .bottom : nil, for: .sizeChanges)
                .onScrollGeometryChange(for: InterpretationScrollPosition.self) { geometry in
                    InterpretationScrollPosition(height: geometry.contentSize.height, bottom: geometry.visibleRect.maxY)
                } action: { previous, current in
                    if previous.height == current.height { followsLatest = current.height - current.bottom < 80 }
                }
                .onChange(of: interpreter.turns.last?.id) { _, _ in
                    if followsLatest { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo("latest", anchor: .bottom) } }
                }
                .overlay(alignment: .bottom) {
                    if !followsLatest {
                        Button("回到最新", systemImage: "arrow.down") {
                            followsLatest = true; proxy.scrollTo("latest", anchor: .bottom)
                        }.font(.subheadline).padding(.horizontal, 16).frame(minHeight: 44).nativeMessageSurface().padding(8)
                    }
                }
        }
    }

    @ViewBuilder private func draft(_ text: String, remote: Bool) -> some View {
        if !text.isEmpty {
            HStack {
                if !remote { Spacer(minLength: 24) }
                VStack(alignment: .leading, spacing: 6) {
                    Label(remote ? "正在识别对方英语" : "正在识别我的中文", systemImage: "waveform")
                        .font(.caption).foregroundStyle(remote ? p.positive : p.tint)
                    Text(text).font(.body).foregroundStyle(p.secondary)
                }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(p.card.opacity(0.82), in: RoundedRectangle(cornerRadius: 16))
                if remote { Spacer(minLength: 24) }
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let message = interpreter.message {
                Label(message, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(p.negative)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("interpretation.error")
            }
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                Text(statusText)
                    .font(.footnote).foregroundStyle(p.subtle).accessibilityIdentifier("interpretation.status")
            }
            HStack(spacing: 12) {
                Button {
                    interpreter.setManualInput(true); composing = true
                } label: {
                    Label("输入文字并预览译文", systemImage: "keyboard")
                        .font(.subheadline).frame(maxWidth: .infinity, minHeight: 48)
                }.nativeMessageSurface().accessibilityIdentifier("interpretation.compose")
                Button {
                    if interpreter.enabled { audio.stopInterpretation() }
                    else { Task { await audio.startInterpretation() } }
                } label: {
                    Image(systemName: interpreter.enabled ? "pause.fill" : "mic.fill")
                        .font(.system(size: 18, weight: .medium)).frame(width: 48, height: 48)
                }.nativeCallSurface(tint: p.tint.opacity(0.12))
                    .accessibilityLabel(interpreter.enabled ? "暂停同传" : "开始同传")
                    .accessibilityIdentifier("interpretation.toggle")
                    .disabled(!audio.canUseTools || interpreter.requesting)
            }
        }.padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: 620).frame(maxWidth: .infinity).background(.bar)
    }

    private var settingsSheet: some View {
        NavigationStack {
            NativeSettingsPage(title: "同传设置") {
                Section {
                    Toggle("同声传译", isOn: Binding(get: { interpreter.enabled }, set: { enabled in
                        if enabled { Task { await audio.startInterpretation() } } else { audio.stopInterpretation() }
                    })).disabled(!audio.canUseTools || interpreter.requesting)
                    LabeledContent("我的语言", value: "中文（简体）")
                    LabeledContent("对方语言", value: "英语")
                    Toggle("自动播放译文", isOn: Binding(get: { interpreter.voiceEnabled }, set: { interpreter.voiceEnabled = $0 }))
                        .disabled(!interpreter.enabled)
                } footer: {
                    Text("对方英语译为中文在本机播放；我的中文译为英语播报给对方。首次使用可能需要下载系统语言资源。手动输入的译文须预览后主动播报。")
                }
                Section {
                    Text("本次通话最多保留最近 80 条原文与译文，仅在此 iPhone 内存中显示。结束通话、退出账号或切换账号后清除。")
                    Text("翻译耗时按实际处理时间计算，包含等待队列；不代表语音网络延迟或对方已听到。")
                }.font(.footnote).foregroundStyle(p.subtle)
            }.toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { settings = false } } }
        }.environment(\.palette, p).presentationDetents([.medium, .large])
    }
}

private struct InterpretationBubble: View {
    let turn: InterpretationTurn
    @Bindable var audio: CloudAudioController
    @Environment(\.palette) private var p
    private var remote: Bool { turn.phrase.remote }
    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            if !remote { Spacer(minLength: 24) }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(remote ? "对方 · 英语" : (turn.phrase.typed ? "我 · 手动输入" : "我 · 中文"))
                    Spacer(minLength: 4)
                    Text(turn.phrase.createdAt, style: .time).monospacedDigit()
                }.font(.caption).foregroundStyle(remote ? p.positive : p.tint)
                Text(turn.phrase.text).font(.subheadline).foregroundStyle(p.secondary).textSelection(.enabled)
                if !turn.translation.isEmpty {
                    Text(turn.translation).font(.body).foregroundStyle(p.text).textSelection(.enabled)
                        .accessibilityIdentifier("interpretation.translation.\(turn.id)")
                }
                switch turn.phase {
                case .queued, .translating:
                    HStack(spacing: 8) { ProgressView(); Text(turn.phase == .queued ? "等待翻译" : "正在翻译") }.font(.footnote)
                case .failed, .cancelled:
                    Button(turn.phase == .failed ? "翻译失败，重试" : "已暂停，重新翻译", systemImage: "arrow.clockwise") {
                        audio.interpreter.retry(turn.id)
                    }.font(.subheadline).frame(minHeight: 44).disabled(!audio.canUseTools)
                case .ready:
                    HStack(spacing: 4) {
                        if let latency = turn.latency { Text(String(format: "翻译耗时 %.1f 秒", latency)).font(.caption).foregroundStyle(p.subtle) }
                        Spacer(minLength: 0)
                        Button { UIPasteboard.general.string = turn.translation } label: {
                            Image(systemName: "doc.on.doc").frame(width: 44, height: 44)
                        }.accessibilityLabel("拷贝译文")
                        Button { audio.speak(turn.translation, toRemote: !remote) } label: {
                            Image(systemName: "speaker.wave.2").frame(width: 44, height: 44)
                        }.accessibilityLabel(remote ? "播放中文" : "向对方播报英语")
                            .disabled(!audio.running || !audio.canUseTools || (!remote && audio.muted))
                    }
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(remote ? p.card.opacity(0.9) : p.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 16))
            if remote { Spacer(minLength: 24) }
        }.accessibilityElement(children: .contain)
    }
}

private struct InterpretationComposer: View {
    @Bindable var audio: CloudAudioController
    var allowsPreviewSeed = false
    @Environment(\.palette) private var p
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var translated = ""
    @State private var requestedText = ""
    @State private var requestID: UUID?
    private enum Field: Hashable { case source, translation }
    @FocusState private var focused: Field?
    private var turn: InterpretationTurn? { audio.interpreter.turns.first { $0.id == requestID } }
    private var pending: Bool { turn.map { [.queued, .translating].contains($0.phase) } ?? false }
    private var ready: Bool { turn?.phase == .ready && text == requestedText && !translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var canSpeak: Bool { ready && audio.running && audio.canUseTools && !audio.muted && translated.count <= 300 }
    var body: some View {
        NavigationStack {
            NativeSettingsPage(title: "手动输入播报") {
                Section("我说的话 · 中文") {
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $text).frame(height: 112).scrollContentBackground(.hidden)
                            .focused($focused, equals: .source).accessibilityLabel("输入中文")
                            .accessibilityIdentifier("interpretation.input")
                        if text.isEmpty {
                            Text("输入中文").foregroundStyle(p.subtle).padding(.top, 8).padding(.leading, 4)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }.font(.body)
                    HStack {
                        Text("\(text.count) / 200 字").font(.footnote).foregroundStyle(p.subtle)
                        Spacer()
                        Button(pending ? "正在翻译" : "翻译预览") {
                            focused = nil; requestedText = text; translated = ""
                            requestID = audio.interpreter.translateTyped(text)
                        }.frame(minHeight: 44).disabled(pending || !audio.canUseTools || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .accessibilityIdentifier("interpretation.preview")
                    }
                }
                if pending { Section { ProgressView("正在翻译为英语") } }
                if turn?.phase == .failed || turn?.phase == .cancelled {
                    Section { Label("翻译未完成，请点翻译预览重试", systemImage: "exclamationmark.circle").foregroundStyle(p.negative) }
                }
                if turn?.phase == .ready && text == requestedText {
                    Section {
                        TextEditor(text: $translated).frame(height: 112).scrollContentBackground(.hidden).font(.body)
                            .focused($focused, equals: .translation)
                            .accessibilityLabel("可编辑英语译文")
                            .accessibilityIdentifier("interpretation.previewText")
                    } header: { Text("将播报给对方 · English") } footer: { Text("可以修改译文；播报按此处内容朗读，最多 300 字。") }
                }
                Section("常用语") {
                    ForEach(["请再说一遍。", "信号不太好，我换个地方。"], id: \.self) { phrase in
                        Button(phrase, systemImage: "plus") { text = phrase }.frame(minHeight: 44)
                    }
                }
                Section {
                    Button("向对方播报英语", systemImage: "speaker.wave.2") { focused = nil; audio.speak(translated, toRemote: true) }
                        .frame(minHeight: 44).disabled(!canSpeak).opacity(canSpeak ? 1 : 0.4)
                        .accessibilityIdentifier("interpretation.speakPreview")
                    Button("拷贝译文", systemImage: "doc.on.doc") { UIPasteboard.general.string = translated }
                        .frame(minHeight: 44).disabled(!ready).opacity(ready ? 1 : 0.4)
                        .accessibilityIdentifier("interpretation.copyPreview")
                    Button("停止播报", systemImage: "stop.fill") { audio.cancelSpeech() }.frame(minHeight: 44)
                } footer: {
                    Text("输入时暂停我方语音识别，通话声音保持正常；译文仅在主动点播报后传给对方，不会作为短信发送。")
                }
            }.toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }.safeAreaInset(edge: .bottom, spacing: 0) {
                if focused != nil {
                    HStack { Spacer(); Button("收起键盘") { focused = nil } }
                        .padding(.horizontal, 20).frame(minHeight: 44).background(.bar)
                }
            }
        }.onAppear {
            #if DEBUG
            // Only the blocked-network screenshot host opts into this fixture.
            if allowsPreviewSeed && requestID == nil && ProcessInfo.processInfo.environment["VOXORA_INTERPRETATION_COMPOSER_PREVIEW"] == "1" {
                text = "请稍等。"; requestedText = text
                requestID = audio.interpreter.translateTyped(text)
                if let phrase = audio.interpreter.localPhrase { audio.interpreter.translated("Please wait.", phrase: phrase) }
                translated = "Please wait."
            }
            #endif
        }.onChange(of: text) { _, value in
            if value.count > 200 { text = String(value.prefix(200)) }
            if value != requestedText { translated = "" }
        }.onChange(of: turn?.phase) { _, phase in
            if phase == .ready && requestedText == text { translated = turn?.translation ?? "" }
        }.onChange(of: audio.toolsRevision) { _, _ in
            text = ""; translated = ""; requestedText = ""; requestID = nil; dismiss()
        }
    }
}
