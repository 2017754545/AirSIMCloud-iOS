import SwiftUI
@preconcurrency import AVFAudio

struct VoicemailInboxView: View {
    @Bindable var store: CloudStore
    var body: some View {
        NativeSettingsPage(title: "语音信箱") {
            Section {
                NavigationLink("语音信箱设置") { VoicemailSettingsView(store: store) }
            }
            Section {
                if store.voicemail.messages.isEmpty {
                    ContentUnavailableView("没有语音留言", systemImage: "recordingtape",
                        description: Text("网关接听未接来电后，留言会同步到此 iPhone"))
                }
                ForEach(store.voicemail.messages) { memo in
                    NavigationLink { VoicemailDetailView(store: store, memo: memo) } label: {
                        VoicemailRow(memo: memo, name: store.displayName(memo.item.peer))
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(store.voicemail.status)
                }
            }
        }
            .accessibilityIdentifier("voicemail.inbox")
            .refreshable {
                await store.refresh()
                if !store.previewMode, let auth=store.credentials { store.voicemail.synchronize(auth:auth,gateways:store.gateways,force:true) }
                await store.voicemail.waitForSync()
            }
            .navigationDestination(item: $store.openedVoicemail) { memo in
                VoicemailDetailView(store: store, memo: memo).id(memo.id)
            }
    }
}
struct VoicemailSettingsView: View {
    @Bindable var store: CloudStore
    private var gateways: [GatewayDTO] { store.gateways.filter { $0.capabilities.contains("voicemail") } }
    var body: some View {
        NativeSettingsPage(title: "语音信箱设置") {
            if gateways.isEmpty {
                Section { ContentUnavailableView("网关尚未提供语音信箱", systemImage: "recordingtape",
                    description: Text("请先升级网关软件并确认网关在线")) }
            }
            ForEach(gateways) { gateway in
                Section(gateway.name) { VoicemailGatewaySettings(store: store, gateway: gateway) }
            }
            Section {
                Text("您好，您拨打的用户暂时无法接听。请在提示音后留言，留言结束后请挂机。")
            } header: {
                Text("来电提示语")
            } footer: {
                Text("网关确认接通后播放提示语和提示音，再录制对方的留言，最长 2 分钟。iPhone 离线时，网关保留留言；iPhone 上线并保存、校验成功后才删除网关原件。")
            }
        }
    }
}
private struct VoicemailGatewaySettings: View {
    @Bindable var store: CloudStore
    let gateway: GatewayDTO
    @State private var saving = false
    @State private var error: String?
    private var policy: VoicemailPolicy? { store.voicemail.policies[gateway.id] }
    var body: some View {
        if let policy {
            Toggle("未接来电自动留言", isOn: Binding(get: { policy.enabled }, set: { save(.init(enabled: $0, ringSeconds: policy.ringSeconds)) }))
                .disabled(saving || !gateway.online)
            Picker("等待接听", selection: Binding(get: { policy.ringSeconds }, set: { save(.init(enabled: policy.enabled, ringSeconds: $0)) })) {
                ForEach([15,20,30,45,60], id: \.self) { Text("\($0) 秒").tag($0) }
            }.disabled(saving || !gateway.online)
        } else { Label(gateway.online ? "正在获取网关设置" : "网关离线", systemImage: "recordingtape").foregroundStyle(.secondary) }
        if saving { ProgressView("正在保存到网关") }
        if let message = error ?? store.voicemail.gatewayErrors[gateway.id] { Text(message).font(.footnote).foregroundStyle(.secondary) }
    }
    private func save(_ policy: VoicemailPolicy) {
        guard let auth = store.credentials else { return }; saving = true; error = nil
        Task { defer { saving = false }
            do { try await store.voicemail.setPolicy(policy, gateway: gateway.id, auth: auth) }
            catch { self.error = error.userFacingDescription }
        }
    }
}
struct VoicemailContactRows: View {
    @Bindable var store: CloudStore
    let numbers: [String]
    private var messages: [LocalVoicemail] {
        let peers = Set(numbers.map { PhoneLocationDirectory.mobile($0) ?? PhoneNumberText.dialable($0) ?? $0 })
        return store.voicemail.messages.filter { peers.contains(PhoneLocationDirectory.mobile($0.item.peer) ?? PhoneNumberText.dialable($0.item.peer) ?? $0.item.peer) }
    }
    var body: some View {
        if messages.isEmpty { Text("没有来自此联系人的语音留言").foregroundStyle(.secondary).padding(.vertical, 12) }
        ForEach(messages) { memo in
            NavigationLink { VoicemailDetailView(store: store, memo: memo) } label: { VoicemailRow(memo: memo, name: nil) }
        }
    }
}
private struct VoicemailRow: View {
    let memo: LocalVoicemail
    let name: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if let name { Text(name).fontWeight(.semibold).lineLimit(1) }
                Text(Date(timeIntervalSince1970: memo.item.createdAt / 1000), format: .dateTime.month().day().hour().minute())
            }
            HStack {
                Text(Duration.seconds(memo.item.duration).formatted(.time(pattern: .minuteSecond))).monospacedDigit()
                if memo.item.partial { Text("部分留言") }
                if !memo.acknowledged { Text("已保存，等待网关确认") }
            }.font(.subheadline).foregroundStyle(.secondary)
        }.padding(.vertical, 4)
    }
}
struct VoicemailDetailView: View {
    @Bindable var store: CloudStore
    let memo: LocalVoicemail
    @State private var playback = VoicemailPlayback()
    @State private var transcription = VoicemailTranscription()
    @State private var contactActions = NativeContactActions()
    @State private var url: URL?
    @State private var error: String?
    @State private var deleting = false
    @Environment(\.dismiss) private var dismiss
    private var current: LocalVoicemail { store.voicemail.messages.first { $0.id == memo.id } ?? memo }
    private var callActive: Bool { store.calls.contains { $0.state != "ended" && !$0.isVoicemail } || store.pendingDial != nil }
    var body: some View {
        ScrollView {
          VStack(spacing: 34) {
            VStack(spacing: 12) {
                NativeContactAvatar(size: 64)
                Text(store.displayName(memo.item.peer)).font(.title2.weight(.semibold)).multilineTextAlignment(.center).textSelection(.enabled)
                if store.displayName(memo.item.peer) != memo.item.peer { Text(memo.item.peer).foregroundStyle(.secondary).textSelection(.enabled) }
                PhoneLocationLabel(number: memo.item.peer, font: .subheadline)
                Text(Date(timeIntervalSince1970:memo.item.createdAt/1000),format:.dateTime.year().month().day().hour().minute())
                    .font(.subheadline).foregroundStyle(.secondary)
            }.frame(maxWidth:.infinity).padding(.top,16)
            VStack {
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    VStack(spacing: 28) {
                      HStack {
                        Text(Duration.seconds(playback.position).formatted(.time(pattern:.minuteSecond))).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        Slider(value: Binding(get: { playback.position }, set: { playback.seek($0) }), in: 0...max(1, memo.item.duration))
                            .accessibilityLabel("留言播放进度")
                        Text("−"+Duration.seconds(max(0,memo.item.duration-playback.position)).formatted(.time(pattern:.minuteSecond)))
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                      }
                      HStack {
                            if let url { ShareLink(item:url) { Image(systemName:"square.and.arrow.up").frame(minWidth:44,minHeight:44) }.accessibilityLabel("共享语音留言") }
                            else { Image(systemName:"square.and.arrow.up").foregroundStyle(.tertiary).frame(minWidth:44,minHeight:44) }
                            Spacer(minLength:12)
                            Button { playback.seek(0) } label: { Image(systemName:"backward.end.fill").frame(minWidth:44,minHeight:44) }.accessibilityLabel("从头播放")
                            Spacer()
                            Button(playback.playing ? "暂停" : "播放", systemImage: playback.playing ? "pause.fill" : "play.fill") {
                                guard let url else { return }; do { try playback.toggle(url) } catch { self.error = error.userFacingDescription }
                            }.labelStyle(.iconOnly).font(.system(size:34)).frame(minWidth:44,minHeight:44).disabled(url == nil || callActive)
                            Spacer()
                            Button("删除留言",systemImage:"trash",role:.destructive) { deleting=true }
                                .labelStyle(.iconOnly).frame(minWidth:44,minHeight:44).disabled(!current.acknowledged)
                      }.font(.title2).buttonStyle(.plain).foregroundStyle(.primary)
                    }.padding(.vertical, 10)
                }
            }
            if callActive { Text("请结束当前通话后播放或听写留言").font(.footnote).foregroundStyle(.secondary) }
            Button { contactActions.create(numbers:[memo.item.peer]) } label: { Label("添加联系人",systemImage:"person.crop.circle.badge.plus").frame(maxWidth:.infinity) }
                .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
            VStack(alignment:.leading,spacing:16) {
                HStack {
                    Text(transcription.transcript?.lowConfidence == true ? "听写文本（低置信度）" : "听写文本").foregroundStyle(.secondary)
                    Spacer()
                    if let value=transcription.transcript {
                        Button("拷贝文本",systemImage:"doc.on.doc") { UIPasteboard.general.string=value.text }.labelStyle(.iconOnly)
                            .frame(minWidth:44,minHeight:44)
                            .accessibilityIdentifier("voicemail.transcript.copy")
                    }
                }
                if let value=transcription.transcript { Text(value.text).font(.body).textSelection(.enabled).accessibilityIdentifier("voicemail.transcript.text") }
                Picker("留言语言",selection:$transcription.locale) { Text("中文（普通话）").tag("zh-CN");Text("英语").tag("en-US") }
                    .disabled(transcription.working).pickerStyle(.menu)
                if transcription.working { HStack { ProgressView();Text("正在转换为文字…") }.font(.subheadline) }
                else {
                    Button(transcription.transcript == nil ? "语音转文字" : "重新听写",systemImage:"text.bubble") {
                        guard let auth=store.credentials else { return };playback.stop()
                        transcription.start(current,files:store.voicemail.files,owner:auth.owner)
                    }.disabled(url == nil || callActive).accessibilityIdentifier("voicemail.transcribe")
                }
                if let error=transcription.error { Text(error).font(.footnote).foregroundStyle(.secondary) }
                Text("在此 iPhone 上识别并保存，音频不会上传用于听写。识别文字可能不准确，请以原音为准。")
                    .font(.footnote).foregroundStyle(.secondary)
            }.frame(maxWidth:.infinity,alignment:.leading)
            Text(current.acknowledged ? "留言已保存到此 iPhone，网关原件已删除" : "留言已保存在此 iPhone，正在等待网关确认；确认后可以删除本机副本")
                .font(.footnote).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.secondary) }
          }.padding(.horizontal,24).padding(.bottom,28).frame(maxWidth:640).frame(maxWidth:.infinity)
        }.navigationTitle("语音留言").navigationBarTitleDisplayMode(.inline)
            .background { ClearGlassBackdrop() }
            .modifier(NativeContactPresentation(actions:contactActions,store:store))
            .task(id: store.credentials?.identity) {
                guard !store.previewMode, let auth = store.credentials else { return }
                do {
                    let loaded = try await store.voicemail.files.audio(memo, owner: auth.owner)
                    guard !Task.isCancelled, store.credentials?.identity == auth.identity else { return }
                    url = loaded
                }
                catch {
                    guard !Task.isCancelled, store.credentials?.identity == auth.identity else { return }
                    self.error = error.userFacingDescription
                }
                guard !Task.isCancelled, store.credentials?.identity == auth.identity else { return }
                await transcription.load(memo,files:store.voicemail.files,owner:auth.owner)
            }
            .onChange(of: store.credentials?.identity) { _, _ in
                playback.stop(deactivate: !callActive); transcription.cancel(); url = nil; deleting = false; dismiss()
            }
            .onDisappear { playback.stop(deactivate: !callActive);transcription.cancel() }
            .onChange(of: callActive) { _, active in if active { playback.stop(deactivate: false);transcription.cancel() } }
            .confirmationDialog("删除此留言？", isPresented: $deleting, titleVisibility: .visible) {
                Button("删除留言", role: .destructive) {
                    guard let auth = store.credentials else { return }; playback.stop();transcription.cancel()
                    Task { do { try await store.voicemail.delete(current, auth: auth); dismiss() } catch { self.error = error.userFacingDescription } }
                }
            }
    }
}
@Observable @MainActor private final class VoicemailPlayback {
    private var player: AVAudioPlayer?
    var playing: Bool { player?.isPlaying ?? false }
    var position: Double { player?.currentTime ?? 0 }
    var duration: Double { player?.duration ?? 1 }
    func toggle(_ url: URL) throws {
        if let player, player.isPlaying { player.pause(); return }
        if player == nil { player = try AVAudioPlayer(contentsOf: url) }
        try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try AVAudioSession.sharedInstance().setActive(true)
        guard player?.play() == true else { throw VoicemailFailure.storage }
    }
    func seek(_ time: Double) { player?.currentTime = min(max(0, time), duration) }
    func stop(deactivate: Bool = true) { let hadPlayer = player != nil; player?.stop(); player = nil; if deactivate && hadPlayer { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) } }
}
