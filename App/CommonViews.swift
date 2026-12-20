import SwiftUI
import AVKit
import UIKit

let canvas = Color(red: 0.035, green: 0.038, blue: 0.05)
let surface = Color(red: 0.085, green: 0.092, blue: 0.112)
let accent = Color(red:0.91,green:0.04,blue:0.09)

@MainActor final class AccountStore: ObservableObject {
    let api = Backend()
    @Published var identity: Identity?
    @Published var restoring = true
    @Published var busy = false
    @Published var error: String?
    func restore() async {
        defer { restoring = false }
        do {
            if try await api.restore() != nil { identity = try await api.membership(analystOnly: false) }
        } catch {
            await api.signOut()
            self.error = error.localizedDescription
        }
    }
    func signIn(_ email: String, _ password: String) async {
        guard !busy else { return }
        busy = true; error = nil
        defer { busy = false }
        do {
            _ = try await api.signIn(email: email, password: password)
            identity = try await api.membership(analystOnly: false)
        } catch {
            await api.signOut(); self.error = error.localizedDescription
        }
    }
    func signOut() async {
        await api.signOut(); identity = nil
    }
}

struct SignIn: View {
    @ObservedObject var account: AccountStore
    @State private var email = ""
    @State private var password = ""
    @State private var show = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Image("Brand").resizable().scaledToFit().frame(width: 82,height: 82)
                Text("OAFLIX STUDIO").font(.system(size: 33, weight: .black))
                Text("Sign in to your Studio account").font(.title3.bold())
                Text("Access is limited to active authorized Studio members.").foregroundStyle(.secondary)
                TextField("Email address", text: $email).textContentType(.emailAddress).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().padding().background(surface, in: RoundedRectangle(cornerRadius: 12))
                HStack {
                    Group { if show { TextField("Password", text: $password).textInputAutocapitalization(.never).autocorrectionDisabled() } else { SecureField("Password", text: $password).textContentType(.password) } }
                    Button { show.toggle() } label: { Image(systemName: show ? "eye.slash" : "eye") }
                }.padding().background(surface, in: RoundedRectangle(cornerRadius: 12))
                if let error = account.error { Text(error).font(.callout).foregroundStyle(.red) }
                Button { Task { await account.signIn(email, password); if account.identity != nil { password = "" } } } label: {
                    HStack { if account.busy { ProgressView().tint(.white) }; Text("Sign in").fontWeight(.bold) }.frame(maxWidth: .infinity).padding().background(accent, in: RoundedRectangle(cornerRadius: 12)).foregroundStyle(.white)
                }.disabled(account.busy || email.isEmpty || password.isEmpty)
                Link("Reset password or request access", destination: URL(string:"https://oaflixstudio.pages.dev")!).font(.footnote)
            }.padding(26).padding(.top, 48)
        }.background(canvas)
    }
}
struct Panel<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { VStack(alignment:.leading,spacing:12) { content }.padding(16).frame(maxWidth:.infinity,alignment:.leading).background(surface,in: RoundedRectangle(cornerRadius:16)) }
}
struct URLPreview: View {
    let url: URL
    var trackWalkthrough=false
    @EnvironmentObject private var guide:WalkthroughCoordinator
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var captured = UIScreen.main.isCaptured
    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if captured { Text("Playback paused while screen capture is active.").foregroundStyle(.white).padding() }
                else if let player { VideoPlayer(player: player).ignoresSafeArea(edges:.bottom).studioSpotlight("admin.preview",when:trackWalkthrough,title:"Preview playback",instruction:"Wait until the actual video is playing.") }
                else { ProgressView() }
            }.navigationTitle("Preview").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Close") { dismiss() } } }
        }.onReceive(Timer.publish(every:0.3,on:.main,in:.common).autoconnect()) { _ in
            if trackWalkthrough && !captured && player?.timeControlStatus == .playing {guide.record("preview-playing",step:"admin.preview")}
        }.onChange(of:guide.current?.id) {id in if trackWalkthrough && id=="admin.download" {dismiss()} }
        .onAppear { let p = AVPlayer(url:url); player = p; if !captured { p.play() } }
            .onDisappear { player?.pause(); player = nil }
            .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
                captured = UIScreen.main.isCaptured; if captured { player?.pause() }
            }
    }
}
struct PreviewItem: Identifiable { let id = UUID(); let url: URL }

struct LaunchIntro: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false
    let title: String
    var body: some View {
        ZStack {
            Color(red:8/255,green:8/255,blue:8/255).ignoresSafeArea()
            VStack(spacing: 13) {
                Image("Brand").resizable().scaledToFit().frame(width: 112,height: 112)
                    .scaleEffect(visible || reduceMotion ? 1 : 0.64)
                    .rotationEffect(.degrees(visible || reduceMotion ? 0 : -20))
                Text(title).font(.system(size:32,weight:.black,design:.rounded)).foregroundStyle(.white)
                    .opacity(visible || reduceMotion ? 1 : 0)
            }
        }.accessibilityLabel(title).onAppear {
            withAnimation(reduceMotion ? nil : .spring(response:0.62,dampingFraction:0.72)){ visible=true }
        }
    }
}
struct CompanionRoot<Content: View>: View {
    @State private var showIntro = true
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        ZStack {
            content.accessibilityHidden(showIntro)
            if showIntro { LaunchIntro(title:title).transition(.opacity).zIndex(1) }
        }.task {
            try? await Task.sleep(nanoseconds:1_200_000_000)
            withAnimation(.easeOut(duration:0.23)) {showIntro=false}
        }
    }
}
