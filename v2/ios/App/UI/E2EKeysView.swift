import SwiftUI
import UniformTypeIdentifiers
import AirSIMMedia

struct E2EKeysView: View {
    @Bindable var store:CloudStore
    @State private var importing=false
    @State private var candidate:E2ETrustRecord?
    @State private var failure:String?
    @State private var revision=UUID()
    private var gatewayIDs:Set<String> {Set(store.gateways.filter{!$0.isPending}.map(\.gatewayId))}
    var body: some View {
        Form {
            Section {
                ForEach(store.gateways.filter{!$0.isPending}) { gateway in
                    VStack(alignment:.leading,spacing:6) {
                        Text(gateway.name)
                        if let owner=store.credentials?.owner,let record=try? E2EKeyVault.load(owner:owner,gateway:gateway.gatewayId) {
                            Text("密钥已导入 · 第 \(record.epoch) 代").font(.subheadline).foregroundStyle(.secondary)
                            Text(record.peerKeyID).font(.caption.monospaced()).textSelection(.enabled)
                        } else {Text("未导入设备密钥").font(.subheadline).foregroundStyle(.secondary)}
                    }.padding(.vertical,4)
                }
                Button("导入设备密钥文件") {importing=true}.disabled(store.credentials==nil || gatewayIDs.isEmpty)
            } footer: {Text("仅导入从网关本机或可信离线设备取得的文件，并核对网关公钥指纹。请勿导入陌生人或服务器发送的密钥文件。密钥保存在这台 iPhone 的系统钥匙串中。")}
            if let failure {Section {Text(failure).foregroundStyle(.red)}}
        }.id(revision).navigationTitle("设备密钥").navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented:$importing,allowedContentTypes:[.json]) { result in
            do {
                guard let owner=store.credentials?.owner else {throw E2EError.untrustedPeer}
                let url=try result.get();let access=url.startAccessingSecurityScopedResource();defer{if access{url.stopAccessingSecurityScopedResource()}}
                let info=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
                guard info.isRegularFile==true,info.isSymbolicLink != true,(info.fileSize ?? 8193)<=8192 else {throw E2EError.invalidEnvelope}
                candidate=try E2EKeyVault.prepare(Data(contentsOf:url),owner:owner,gateways:gatewayIDs);failure=nil
            } catch {failure="无法导入。请确认文件属于当前账号、成员与网关，且没有回退到旧密钥。"}
        }
        .confirmationDialog("核对网关公钥指纹",isPresented:Binding(get:{candidate != nil},set:{if !$0{candidate=nil}}),titleVisibility:.visible) {
            Button("指纹一致，保存密钥") {
                do {
                    guard let candidate,let owner=store.credentials?.owner else {throw E2EError.untrustedPeer}
                    try E2EKeyVault.save(candidate,owner:owner,gateways:gatewayIDs);self.candidate=nil;revision=UUID()
                } catch {failure="密钥未保存，请解锁 iPhone 并确认当前账号后重试。";candidate=nil}
            }
            Button("取消",role:.cancel){candidate=nil}
        } message: {Text(candidate?.peerKeyID ?? "")}
    }
}
