import SwiftUI
import AVFAudio

struct InterpretationView: View {
    @Bindable var audio: CloudAudioController
    @Environment(\.palette) private var p
    @State private var text = ""
    var body: some View {
        NativeSettingsPage(title: "同声传译") {
            Section {
                Toggle(isOn: Binding(get: { audio.interpreter.enabled }, set: { enabled in
                    if enabled { Task { await audio.startInterpretation() } } else { audio.stopInterpretation() }
                })) { Text(audio.interpreter.requesting ? "正在准备语音识别" : "中英同声传译") }
                    .disabled(!audio.canUseTools || audio.interpreter.requesting)
                Toggle("自动播放译文", isOn: Binding(get: { audio.interpreter.voiceEnabled }, set: { audio.interpreter.voiceEnabled = $0 }))
                    .disabled(!audio.interpreter.enabled)
            } footer: {
                Text("对方英语译为中文在本机播放；你的中文译为英语发送给对方。关闭自动播放后，仅显示文字。首次使用可能需要下载语言资源。")
            }
            if !audio.running { Section { Label(audio.status, systemImage: "waveform").foregroundStyle(.secondary) } }
            translationSection(title: "对方 · English → 中文", source: audio.interpreter.remoteText,
                translation: audio.interpreter.remoteTranslation, prompt: "等待对方说话", remote: true)
            translationSection(title: "我方 · 中文 → English", source: audio.interpreter.localText,
                translation: audio.interpreter.localTranslation, prompt: "等待你说话", remote: false)
            Section("输入中文，翻译后发声") {
                TextField("输入你想说的话", text: $text, axis: .vertical).lineLimit(3...6)
                    .accessibilityIdentifier("interpretation.input")
                Button("翻译为英语") { audio.interpreter.translateTyped(text) }.buttonStyle(.borderless)
                    .disabled(!audio.canUseTools || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let message = audio.interpreter.message { Section {} footer: { Text(message) } }
        }.onChange(of: audio.interpreter.voiceEnabled) { _, enabled in if !enabled { audio.cancelSpeech() } }
    }
    private func translationSection(title: String, source: String, translation: String, prompt: String, remote: Bool) -> some View {
        Section(title) {
            Text(source.isEmpty ? prompt : source).foregroundStyle(source.isEmpty ? p.subtle : p.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(translation.isEmpty ? "译文将显示在这里" : translation)
                .foregroundStyle(translation.isEmpty ? p.subtle : p.tint).textSelection(.enabled)
            if !translation.isEmpty {
                Button(remote ? "播放中文" : "向对方播放英语", systemImage: "speaker.wave.2") { audio.speak(translation, toRemote: !remote) }
                    .buttonStyle(.borderless).disabled(!audio.canUseTools || (!remote && audio.muted))
            }
        }
    }
}

struct CallQualityView: View {
    @Bindable var audio: CloudAudioController
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            CallQualityDetails(audio: audio, now: context.date)
        }
    }
}
private struct CallQualityDetails: View {
    @Bindable var audio: CloudAudioController
    let now: Date
    @Environment(\.palette) private var p
    private var healthy: Bool {
        audio.running && !audio.quality.stale(at: now.timeIntervalSince1970) && audio.localIssue == nil && audio.renderedFrames > 0
    }
    private func level(_ peak: Int32) -> String {
        peak > 0 ? String(format: "%.0f dBFS", 20 * log10(Double(peak) / 32768)) : "静音"
    }
    var body: some View {
        NativeSettingsPage(title: "通话质量") {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(audio.localIssue != nil ? "本机音频异常" : (healthy ? "音频正在传输" : "等待音频数据"))
                            .font(.headline).foregroundStyle(p.text)
                        Text(audio.localIssue ?? audio.status).font(.subheadline).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "waveform.path.ecg").foregroundStyle(healthy ? p.positive : p.subtle)
                }.padding(.vertical, 6)
            }
            Section("网络") {
                NativeValueRow(title: "云端往返延迟", value: audio.quality.rttMilliseconds.map { String(format: "%.0f ms", $0) } ?? "待测")
                NativeValueRow(title: "接收间隔抖动", value: audio.quality.receivedFrames > 1 ? String(format: "%.1f ms", audio.quality.jitterMilliseconds) : "待测")
                NativeValueRow(title: "播放缓冲丢弃", value: "\(audio.quality.playbackDrops) 帧")
            }
            Section("音频通道") {
                NativeValueRow(title: "已接收", value: "\(audio.quality.receivedFrames) 帧")
                NativeValueRow(title: "已发送", value: "\(audio.quality.sentFrames) 帧")
                NativeValueRow(title: "麦克风采集", value: "\(audio.microphoneFrames) 帧")
                NativeValueRow(title: "已送至输出", value: "\(audio.renderedFrames) 帧")
                NativeValueRow(title: "采集 / 输出峰值", value: "\(level(audio.inputPeak)) / \(level(audio.outputPeak))")
                NativeValueRow(title: "本机音频模式", value: "\(audio.hardwareMode) · 重启 \(audio.hardwareRestarts) 次")
                NativeValueRow(title: "音频输出", value: audio.outputName)
                NativeValueRow(title: "格式", value: "PCM · 8 kHz · 20 ms")
            }
            Section {
                NativeValueRow(title: "采集缓冲丢弃", value: "\(audio.capturedSampleDrops) 采样")
                NativeValueRow(title: "发送缓冲丢弃", value: "\(audio.uplinkQueueDrops) 帧")
                NativeValueRow(title: "播放缺帧", value: "\(audio.outputMissingSamples) 采样")
            } header: { Text("缓冲") } footer: {
                Text("计数覆盖当前通话阶段。延迟为此 iPhone 到云端的往返时间；抖动根据收到音频帧的间隔计算。以上指标不代表运营商网络的丢包率或端到端语音延迟。")
            }
            Section { Button("重新连接音频") { audio.reconnect() }.buttonStyle(.borderless) }
        }
    }
}

struct RecordingsView: View {
    @Bindable var store: CloudStore
    private var recorder: CloudCallRecorder { store.audio.recorder }
    private var isInCall: Bool {
        store.pendingDial != nil || store.calls.contains { ["incoming", "dialing", "connecting", "active", "held", "ending"].contains($0.state) }
    }
    @Environment(\.palette) private var p
    @State private var playback = CloudRecordingPlayer()
    @State private var deleting: CallRecording?
    var body: some View {
        NativeSettingsPage(title: "通话录音") {
            Section {} footer: { Text("保存在此 iPhone，不上传云端") }
            if recorder.recordings.isEmpty {
                EmptyCloudView(title: "还没有录音", message: "接通后在通话页面手动开启，结束后可在这里回放和分享", symbol: "waveform")
            }
            ForEach(recorder.recordings) { recording in
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(recording.created, format: .dateTime.month().day().hour().minute()).font(.headline)
                                Text("\(Duration.seconds(recording.duration).formatted(.time(pattern: .minuteSecond))) · \(recording.channels == 2 ? "双声道 · 本机 / 对方" : "单声道")").font(.subheadline).monospacedDigit().foregroundStyle(p.subtle)
                            }
                            Spacer()
                            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                                Button {
                                    playback.toggle(recording, isInCall: isInCall)
                                } label: {
                                    Image(systemName: playback.playing == recording.id && playback.isPlaying ? "pause.circle" : "play.circle")
                                        .font(.system(size: 32)).frame(width: 48, height: 48)
                                }.accessibilityLabel("播放或暂停录音").disabled(isInCall)
                            }
                        }
                        HStack {
                            ShareLink(item: recording.url) { Label("分享", systemImage: "square.and.arrow.up") }.frame(minHeight: 44)
                            Spacer()
                            Button("删除", systemImage: "trash", role: .destructive) { deleting = recording }.frame(minHeight: 44)
                        }.font(.subheadline)
                    }.padding(.vertical, 8).buttonStyle(.borderless)
                }
            }
            if isInCall { Text("通话结束后可播放录音").font(.footnote).foregroundStyle(p.subtle) }
            if let message = playback.message { Text(message).font(.footnote).foregroundStyle(p.subtle) }
            if let message = recorder.message { Text(message).font(.footnote).foregroundStyle(p.subtle) }
        }.navigationBarTitleDisplayMode(.inline).task { recorder.reload() }.onDisappear { playback.stop() }
            .onChange(of: isInCall) { _, active in if active { playback.stop() } }
            .confirmationDialog("删除这段录音？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("删除录音", role: .destructive) {
                    if let deleting { if playback.playing == deleting.id { playback.stop() }; recorder.delete(deleting) }
                    deleting = nil
                }
                Button("取消", role: .cancel) { deleting = nil }
            }
    }
}
