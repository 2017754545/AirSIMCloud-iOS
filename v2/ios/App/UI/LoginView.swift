import SwiftUI
import UIKit

struct LoginView: View {
    @Bindable var store: CloudStore
    @Environment(\.palette) private var p
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var inputFontSize: CGFloat = 16
    @AppStorage("cloud-v2-member") private var member = ""
    @State private var password = ""
    @State private var passwordVisible = false
    @State private var totp = ""
    @State private var verification = LoginVerification()
    @State private var nativeAuthorization = NativeLoginAuthorization()
    private enum Field: Hashable { case member, password, totp }
    @FocusState private var focusedField: Field?
    private var dark: Bool { colorScheme == .dark }
    private var needsCode: Bool { verification.mode == .email || verification.mode == .totp }
    private var canSubmit: Bool {
        !store.busy && !verification.sending && verification.canSubmit &&
        !member.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty && (!needsCode || totp.count == 6)
    }
    var body: some View {
        ScrollViewReader { proxy in
            GeometryReader { geometry in
                let availableHeight = geometry.size.height.isFinite ? max(0, geometry.size.height) : 0
                ZStack {
                    backdrop
                    ScrollView {
                        VStack(spacing: 24) {
                            brand(iconSize: availableHeight < 650 ? 72 : 88)
                            card
                            footer
                        }.frame(maxWidth: 480)
                            .accessibilityElement(children: .contain).accessibilityIdentifier("login.content")
                            .padding(.horizontal, geometry.size.width < 375 ? 16 : 24)
                            .padding(.vertical, 24)
                            .frame(minHeight: availableHeight, alignment: .center)
                            .frame(maxWidth: .infinity)
                    }.scrollDismissesKeyboard(.interactively)
                        .scrollBounceBehavior(.basedOnSize)
                        .accessibilityIdentifier("login.viewport")
                }
            }
            .onChange(of: focusedField) { _, field in reveal(field, in: proxy) }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidChangeFrameNotification)) { _ in reveal(focusedField, in: proxy) }
        }
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if focusedField != nil {
                HStack { Spacer(); Button("完成") { focusedField = nil }.accessibilityIdentifier("login.dismissKeyboard") }
                    .padding(.horizontal, 20).frame(minHeight: 44).background(.bar)
            }
        }
        .onDisappear { focusedField = nil; passwordVisible = false }
        .task {
            #if DEBUG
            if store.previewMode { verification.usePreview(passwordOnly: ProcessInfo.processInfo.environment["VOXORA_PASSWORD_LOGIN_PREVIEW"] == "1"); return }
            #endif
            await verification.load(store.api)
        }
        .onChange(of: member) { _, _ in verification.invalidate(); totp = "" }
        .onChange(of: password) { _, _ in verification.invalidate(); totp = "" }
    }
    private var backdrop: some View {
        LinearGradient(colors: dark ? [Color(hex: 0x091222), Color(hex: 0x15213A), Color(hex: 0x171A30)] :
                       [Color(hex: 0xF1F7FF), Color(hex: 0xE5EDFE), Color(hex: 0xF0ECFF)], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(alignment: .topLeading) {
                Circle().fill(Color.cyan.opacity(dark ? 0.08 : 0.06)).frame(width: 340, height: 340).blur(radius: 70).offset(x: -160, y: -80)
            }.ignoresSafeArea().accessibilityHidden(true)
    }
    private func brand(iconSize: CGFloat) -> some View {
        VStack(spacing: 10) {
            Image("VOXORAMark").resizable().scaledToFit().frame(width: iconSize, height: iconSize)
                .clipShape(RoundedRectangle(cornerRadius: iconSize * 0.23)).accessibilityHidden(true)
            Text("Voxora").font(.title2.weight(.semibold))
            Text("让声音连接世界").font(.subheadline).foregroundStyle(p.subtle)
        }.frame(maxWidth: .infinity).foregroundStyle(p.text)
            .accessibilityElement(children: .contain).accessibilityIdentifier("login.brand")
    }
    private var card: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("登录").font(.title3.weight(.semibold))
            VStack(spacing: 12) {
                inputSurface(label: member.isEmpty ? "" : "用户名") {
                    TextField("用户名", text: $member).textContentType(.username)
                        .font(.system(size: inputFontSize))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focusedField, equals: .member).submitLabel(.next)
                        .onSubmit { focusedField = .password }.accessibilityIdentifier("login.member").id(Field.member)
                }
                inputSurface(label: password.isEmpty ? "" : "密码") {
                    HStack(spacing: 8) {
                    if passwordVisible {
                        TextField("密码", text: $password).textContentType(.password)
                            .font(.system(size: inputFontSize))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .focused($focusedField, equals: .password).submitLabel(.done)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("login.password")
                    } else {
                    SecureField("密码", text: $password).textContentType(.password)
                        .font(.system(size: inputFontSize))
                        .focused($focusedField, equals: .password).submitLabel(needsCode ? .next : .done)
                        .frame(minHeight: 44)
                        .onSubmit { focusedField = needsCode ? .totp : nil }.accessibilityIdentifier("login.password")
                    }
                    Button { passwordVisible.toggle() } label: {
                        Image(systemName: passwordVisible ? "eye.slash" : "eye").foregroundStyle(p.subtle).frame(width: 44, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel(passwordVisible ? "隐藏密码" : "显示密码")
                    }.id(Field.password)
                }
                if needsCode {
                    inputSurface {
                        TextField(verification.codePrompt, text: $totp).keyboardType(.numberPad).textContentType(.oneTimeCode)
                            .focused($focusedField, equals: .totp).accessibilityIdentifier("login.totp").id(Field.totp)
                            .onChange(of: totp) { _, value in
                                let digits = String(value.filter { $0.isASCII && $0.isNumber }.prefix(6))
                                if digits != value { totp = digits }
                            }
                    }
                }
            }
            if verification.mode == .email { emailCodeAction }
            if let error = verification.errorMessage {
                VStack(alignment: .leading, spacing: 8) {
                    Text(error).font(.footnote).foregroundStyle(p.secondary)
                    if verification.mode == nil { Button("重新连接") { Task { await verification.load(store.api) } } }
                }
            }
            Button(action: submit) {
                Text(store.busy ? "正在登录…" : "登录").font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 48)
                    .background(LinearGradient(colors: [Color(hex: 0x087CFB), Color(hex: 0x075DEB)], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 16))
            }.buttonStyle(.plain).disabled(!canSubmit).opacity(canSubmit ? 1 : 0.55).accessibilityIdentifier("login.submit")
            if verification.nativeLogin.passkey || verification.nativeLogin.apple {
                VStack(spacing: 16) {
                    HStack(spacing: 12) {
                        if !typeSize.isAccessibilitySize { Rectangle().fill(p.separator).frame(height: 1) }
                        Text("其他登录方式").font(.footnote).foregroundStyle(p.subtle)
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                            .layoutPriority(1).accessibilityIdentifier("login.otherMethods")
                        if !typeSize.isAccessibilitySize { Rectangle().fill(p.separator).frame(height: 1) }
                    }.frame(maxWidth: .infinity)
                    HStack(spacing: 24) {
                        if verification.nativeLogin.passkey { nativeButton(.passkey, symbol: "person.badge.key.fill", label: "使用通行密钥登录", id: "login.passkey") }
                        if verification.nativeLogin.apple { nativeButton(.apple, symbol: "apple.logo", label: "通过 Apple 登录", id: "login.apple") }
                    }.frame(maxWidth: .infinity)
                    Text("首次请在账号与安全中绑定").font(.caption).foregroundStyle(p.subtle)
                }
            }
        }.padding(24).foregroundStyle(p.text).modifier(LoginGlassCard())
            .accessibilityElement(children: .contain).accessibilityIdentifier("login.card")
    }
    private func inputSurface<Content: View>(label: String = "", @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.isEmpty ? " " : label).font(.caption2).foregroundStyle(p.subtle).accessibilityHidden(true)
            content().font(.subheadline).frame(minHeight: 44)
        }.padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 56)
            .background(Color.white.opacity(dark ? 0.09 : 0.66), in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Color.white.opacity(dark ? 0.10 : 0.16), lineWidth: 0.5) }
    }
    private func nativeButton(_ kind: NativeLoginKind, symbol: String, label: String, id: String) -> some View {
        Button {
            focusedField = nil
            Task { await store.signInNative(member: member, kind: kind, authorization: nativeAuthorization) }
        } label: {
            Image(systemName: symbol).font(.system(size: 23, weight: .medium))
                .foregroundStyle(kind == .passkey ? p.tint : p.text)
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(dark ? 0.20 : 0.65), in: Circle())
                .overlay { Circle().strokeBorder(Color.white.opacity(dark ? 0.10 : 0.16), lineWidth: 0.5) }
        }.buttonStyle(.plain).accessibilityLabel(label).accessibilityIdentifier(id)
            .disabled(store.busy || member.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    private var emailCodeAction: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let wait = max(0, Int(ceil(verification.resendAt.timeIntervalSince(context.date))))
            Button(verification.sending ? "正在发送…" : wait > 0 ? "\(wait) 秒后重新发送" : "发送邮箱验证码") {
                focusedField = nil; totp = ""
                Task { await verification.send(store.api, member: member, password: password) }
            }.disabled(verification.sending || wait > 0 || member.isEmpty || password.isEmpty || store.busy)
                .accessibilityIdentifier("login.sendEmailCode")
        }
    }
    private var footerLayout: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 18))
    }
    private var footer: some View {
        footerLayout {
            NavigationLink { HelpView().toolbar(.visible, for: .navigationBar) } label: {
                Text("连接与账号帮助").multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, minHeight: 44)
            }.accessibilityIdentifier("login.help")
            if !typeSize.isAccessibilitySize { Rectangle().fill(p.separator).frame(width: 1, height: 16) }
            NavigationLink { LoginLegalView().toolbar(.visible, for: .navigationBar) } label: {
                Text("隐私与许可").multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, minHeight: 44)
            }
                .accessibilityIdentifier("login.legal")
        }.font(.footnote).frame(maxWidth: .infinity)
    }
    private func reveal(_ field: Field?, in proxy: ScrollViewProxy) {
        guard let field else { return }
        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(field, anchor: .center) }
    }
    private func submit() {
        guard canSubmit else { return }
        focusedField = nil
        Task {
            let success = await store.signIn(member: member, password: password, totp: totp, rememberDevice: true, emailChallenge: verification.challenge)
            totp = ""; verification.invalidate()
            if success { password = "" }
        }
    }
}
private struct LoginLegalView: View {
    var body: some View {
        NativeSettingsPage(title: "隐私与许可") { Section { LegalLinks() } }
    }
}
private struct LoginGlassCard: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.palette) private var p
    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceTransparency {
            content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 32))
                .overlay { RoundedRectangle(cornerRadius: 32).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5) }
        } else { content.background(p.card, in: RoundedRectangle(cornerRadius: 32)) }
        #else
        content.background(p.card, in: RoundedRectangle(cornerRadius: 32))
        #endif
    }
}
