import SwiftUI
import AVFAudio

struct InterpretationView: View {
    @Bindable var audio: CloudAudioController
    @Environment(\.palette) private var p
    @State private var text = ""
    var body: some View {
        CloudPage(title: "同声传译") {
            if !audio.running { Label(audio.status, systemImage: "waveform").font(.footnote).foregroundStyle(p.secondary) }
            CloudCard {
                Toggle(isOn: Binding(get: { audio.interpreter.enabled }, set: { enabled in
                    if enabled { Task { await audio.startInterpretation() } } else { audio.stopInterpretation() }
                })) {
                    Label(audio.interpreter.requesting ? "正在准备语音识别" : "中英同声传译", systemImage: "character.bubble")
                }.padding(.vertical, 16).disabled(!audio.canUseTools || audio.interpreter.requesting)
                Divider().overlay(p.separator)
                Toggle("自动播放译文", isOn: Binding(get: { audio.interpreter.voiceEnabled }, set: { audio.interpreter.voiceEnabled = $0 })).padding(.vertical, 16).disabled(!audio.interpreter.enabled)
            }
            Text("对方英语译为中文在本机播放；你的中文译为英语发送给对方。关闭自动播放后，仅显示文字。首次使用可能需要下载语言资源。")
                .font(.footnote).foregroundStyle(p.subtle)
            translationCard(title: "对方 · English → 中文", source: audio.interpreter.remoteText, translation: audio.interpreter.remoteTranslation, prompt: "等待对方说话", remote: true)
            translationCard(title: "我方 · 中文 → English", source: audio.interpreter.localText, translation: audio.interpreter.localTranslation, prompt: "等待你说话", remote: false)
            CloudSectionHeading(title: "输入中文，翻译后发声")
            TextField("输入你想说的话", text: $text, axis: .vertical).lineLimit(3...6).padding(16)
                .background(p.card, in: RoundedRectangle(cornerRadius: 16)).accessibilityIdentifier("interpretation.input")
            Button("翻译为英语") { audio.interpreter.translateTyped(text) }.buttonStyle(PrimaryCloudButton())
                .disabled(!audio.canUseTools || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if let message = audio.interpreter.message { Label(message, systemImage: "info.circle").font(.footnote).foregroundStyle(p.secondary) }
        }.navigationBarTitleDisplayMode(.inline)
            .onChange(of: audio.interpreter.voiceEnabled) { _, enabled in if !enabled { audio.cancelSpeech() } }
    }
    private func translationCard(title: String, source: String, translation: String, prompt: String, remote: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CloudSectionHeading(title: title)
            CloudCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text(source.isEmpty ? prompt : source).font(.body).foregroundStyle(source.isEmpty ? p.subtle : p.text).frame(maxWidth: .infinity, alignment: .leading)
                    Divider().overlay(p.separator)
                    Text(translation.isEmpty ? "译文将显示在这里" : translation).font(.body).foregroundStyle(translation.isEmpty ? p.subtle : p.tint).textSelection(.enabled)
                    if !translation.isEmpty {
                        Button(remote ? "播放中文" : "向对方播放英语", systemImage: "speaker.wave.2") { audio.speak(translation, toRemote: !remote) }
                            .font(.subheadline).frame(minHeight: 44).disabled(!audio.canUseTools || (!remote && audio.muted))
                    }
                }.padding(.vertical, 16)
            }
        }
    }
}

struct CallQualityView: View {
    @Bindable var audio: CloudAudioController
    @Environment(\.palette) private var p
    private func level(_ peak: Int32) -> String {
        peak > 0 ? String(format: "%.0f dBFS", 20 * log10(Double(peak) / 32768)) : "静音"
    }
    var body: some View {
        CloudPage(title: "通话质量") {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let stale = audio.quality.stale(at: context.date.timeIntervalSince1970)
                let healthy = audio.running && !stale && audio.localIssue == nil && audio.renderedFrames > 0
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 16) {
                        Image(systemName: "waveform.path.ecg").font(.system(size: 28, weight: .light)).foregroundStyle(healthy ? p.positive : p.subtle)
                            .frame(width: 64, height: 64).background(p.card, in: RoundedRectangle(cornerRadius: 20))
                        VStack(alignment: .leading, spacing: 6) {
                            Text(audio.localIssue != nil ? "本机音频异常" : (healthy ? "音频正在传输" : "等待音频数据")).font(.title3.weight(.medium))
                            Text(audio.localIssue ?? audio.status).font(.subheadline).foregroundStyle(p.subtle)
                        }
                    }
                    CloudCard {
                        CloudRow(title: "云端往返延迟", symbol: "arrow.left.arrow.right", value: audio.quality.rttMilliseconds.map { String(format: "%.0f ms", $0) } ?? "待测", disclosure: false)
                        Divider().overlay(p.separator)
                        CloudRow(title: "接收间隔抖动", symbol: "waveform.path", value: audio.quality.receivedFrames > 1 ? String(format: "%.1f ms", audio.quality.jitterMilliseconds) : "待测", disclosure: false)
                        Divider().overlay(p.separator)
                        CloudRow(title: "播放缓冲丢弃", symbol: "speaker.slash", value: "\(audio.quality.playbackDrops) 帧", disclosure: false)
                    }
                    CloudSectionHeading(title: "音频通道")
                    CloudCard {
                        CloudRow(title: "已接收", symbol: "arrow.down", value: "\(audio.quality.receivedFrames) 帧", disclosure: false)
                        CloudRow(title: "已发送", symbol: "arrow.up", value: "\(audio.quality.sentFrames) 帧", disclosure: false)
                        CloudRow(title: "麦克风采集", symbol: "mic", value: "\(audio.microphoneFrames) 帧", disclosure: false)
                        CloudRow(title: "已送至输出", symbol: "speaker.wave.2", value: "\(audio.renderedFrames) 帧", disclosure: false)
                        CloudRow(title: "采集 / 输出峰值", symbol: "waveform", value: "\(level(audio.inputPeak)) / \(level(audio.outputPeak))", disclosure: false)
                        CloudRow(title: "本机音频模式", symbol: "hifispeaker", value: "\(audio.hardwareMode) · 重启 \(audio.hardwareRestarts) 次", disclosure: false)
                        CloudRow(title: "音频输出", symbol: "speaker.wave.2", value: audio.outputName, disclosure: false)
                        CloudRow(title: "采集缓冲丢弃", symbol: "mic.slash", value: "\(audio.capturedSampleDrops) 采样", disclosure: false)
                        CloudRow(title: "发送缓冲丢弃", symbol: "arrow.up", value: "\(audio.uplinkQueueDrops) 帧", disclosure: false)
                        CloudRow(title: "播放缺帧", symbol: "speaker.slash", value: "\(audio.outputMissingSamples) 采样", disclosure: false)
                        CloudRow(title: "格式", symbol: "waveform", value: "PCM · 8 kHz · 20 ms", disclosure: false)
                    }
                    Text("计数覆盖当前通话阶段。延迟为此 iPhone 到云端的往返时间；抖动根据收到音频帧的间隔计算。播放缓冲丢弃反映本机播放情况。以上指标不代表运营商网络的丢包率或端到端语音延迟。")
                        .font(.footnote).foregroundStyle(p.subtle)
                }
            }
            Button("重新连接音频") { audio.reconnect() }.buttonStyle(PrimaryCloudButton())
        }.navigationBarTitleDisplayMode(.inline)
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
            Label("保存在此 iPhone，不上传云端", systemImage: "iphone").font(.subheadline).foregroundStyle(p.subtle)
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
                    }.padding(.vertical, 16)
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
