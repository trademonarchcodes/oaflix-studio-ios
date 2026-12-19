import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

@main struct OAFLIXStudio: App {
    @StateObject private var account = AccountStore()
    var body: some Scene {
        WindowGroup {
            CompanionRoot(title:"OAFLIX STUDIO") {
                if account.restoring { ProgressView("Checking account…").frame(maxWidth:.infinity,maxHeight:.infinity).background(canvas) }
                else if let identity = account.identity { StudioTabs(account:account,identity:identity).id(identity.account.id) }
                else { SignIn(account:account) }
            }.preferredColorScheme(.dark).tint(accent).task { await account.restore() }
        }
    }
}
@MainActor final class StudioStore: ObservableObject {
    let api: Backend
    let identity: Identity
    @Published var submissions: [Submission] = []
    @Published var library: [PublishedTitle] = []
    @Published var notifications: [StudioNotice] = []
    @Published var trailers: [TrailerReview] = []
    @Published var courses: [StudioCourse] = []
    @Published var error: String?
    @Published var busy = false
    init(api: Backend, identity: Identity) { self.api = api; self.identity = identity }
    func reload() async {
        guard !busy else { return }
        busy = true; error = nil; defer { busy = false }
        do {
            submissions = try await api.submissions(identity)
            library = try await api.library(identity, submissions:submissions)
            notifications = try await api.notifications(identity)
        } catch { self.error = error.localizedDescription }
    }
    func reloadExtras() async {
        do { courses = try await api.courses(identity) } catch { self.error = error.localizedDescription }
        if identity.role == .superAdmin {
            do { trailers = try await api.trailerReviews(identity) } catch { self.error = error.localizedDescription }
        }
    }
    func replace(_ row: Submission) {
        if let index = submissions.firstIndex(where: { $0.id == row.id }) { submissions[index] = row }
        else { submissions.insert(row,at:0) }
    }
    var isPublisher: Bool { Backend.publishers.contains(identity.role) }
}
struct StudioTabs: View {
    @ObservedObject var account: AccountStore
    @StateObject private var store: StudioStore
    init(account: AccountStore, identity: Identity) {
        self.account = account
        _store = StateObject(wrappedValue:StudioStore(api:account.api,identity:identity))
    }
    var body: some View {
        TabView {
            NavigationStack { StudioHome(store:store) }.tabItem { Label("Home",systemImage:"house.fill") }
            NavigationStack { SubmissionList(store:store) }.tabItem { Label(store.identity.role == .creator ? "Submissions":"Reviews",systemImage:"film.stack") }
            if store.isPublisher { NavigationStack { NewDraftView(store:store) }.tabItem { Label("Create",systemImage:"plus.circle.fill") } }
            if store.identity.role != .moderator { NavigationStack { LibraryView(store:store) }.tabItem { Label("Library",systemImage:"rectangle.stack") } }
            NavigationStack { StudioProfile(store:store,account:account) }.tabItem { Label("Profile",systemImage:"person.crop.circle") }
        }.task { await store.reload() }.alert("OAFLIX Studio",isPresented: Binding(get:{ store.error != nil },set:{ if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
        } message: { Text(store.error ?? "") }
    }
}
struct StudioHome: View {
    @ObservedObject var store: StudioStore
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                HStack {
                    Image("Brand").resizable().scaledToFit().frame(width:42,height:42)
                    VStack(alignment:.leading) { Text("OAFLIX STUDIO").font(.headline.bold()); Text(store.identity.role.label).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    NavigationLink { NotificationsView(store:store) } label: { Image(systemName:"bell").font(.title2).overlay(alignment:.topTrailing) { if store.notifications.contains(where:{$0.read_at == nil}) { Circle().fill(accent).frame(width:8,height:8) } } }
                }
                Text("Your dashboard").font(.largeTitle.bold())
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:12) {
                    metric("Drafts",store.submissions.filter{$0.status=="draft"}.count,"square.and.pencil")
                    metric("Awaiting review",store.submissions.filter{$0.status=="pending"}.count,"clock")
                    metric("Approved",store.submissions.filter{$0.status=="approved"}.count,"checkmark.seal")
                    metric("Published",store.library.filter(\.is_published).count,"play.rectangle")
                }
                if store.isPublisher {
                    Panel {
                        Label("Create new content",systemImage:"plus.circle").font(.headline)
                        Text("Movies, series, episodes, animation, short clips, courses and sermons.").font(.subheadline).foregroundStyle(.secondary)
                        NavigationLink { NewDraftView(store:store) } label: { Text("Start a submission").fontWeight(.semibold).frame(maxWidth:.infinity).padding().background(accent,in:RoundedRectangle(cornerRadius:10)).foregroundStyle(.white) }
                    }
                }
                Text("Recent submissions").font(.headline)
                if store.busy { ProgressView() }
                if store.submissions.isEmpty && !store.busy { Text("No accessible submissions yet.").foregroundStyle(.secondary) }
                ForEach(store.submissions.prefix(5)) { row in NavigationLink { SubmissionDetail(store:store,initial:row) } label: { SubmissionRow(row:row) }.buttonStyle(.plain) }
            }.padding()
        }.background(canvas).navigationTitle("Studio").navigationBarTitleDisplayMode(.inline).refreshable { await store.reload() }
    }
    func metric(_ label: String,_ value:Int,_ icon:String) -> some View {
        Panel { Image(systemName:icon).foregroundStyle(accent); Text(String(value)).font(.system(size:32,weight:.bold)); Text(label).font(.caption).foregroundStyle(.secondary) }
    }
}
struct SubmissionRow: View {
    let row: Submission
    var body: some View {
        Panel {
            HStack {
                Image(systemName:"film").font(.title2).foregroundStyle(accent).frame(width:42)
                VStack(alignment:.leading,spacing:5) { Text(row.title).font(.headline).lineLimit(2); Text((ContentKind(rawValue:row.content_type)?.label ?? row.content_type)+" • "+row.producer).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                Spacer()
                Text(row.status.capitalized).font(.caption.bold()).foregroundStyle(row.status=="approved" ? .green : row.status=="rejected" ? .red : .orange)
            }
        }
    }
}
struct SubmissionList: View {
    @ObservedObject var store: StudioStore
    @State private var filter = "All"
    @State private var query = ""
    var filtered: [Submission] {
        store.submissions.filter { (filter=="All" || $0.status==filter.lowercased()) && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)) }
    }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                GuidedFeature(id: "filter-submissions", title: "Filter submissions", detail: "Status filters narrow the accessible list without altering any submission.", instruction: "Choose a different status in the highlighted picker.", token: filter) {
                    Picker("Status",selection:$filter) { ForEach(["All","Draft","Pending","Approved","Rejected"],id:\.self) { Text($0).tag($0) } }.pickerStyle(.menu)
                }
                if filtered.isEmpty { Text("No matching submissions.").foregroundStyle(.secondary).padding() }
                ForEach(filtered) { row in NavigationLink { SubmissionDetail(store:store,initial:row) } label: { SubmissionRow(row:row) }.buttonStyle(.plain) }
            }.padding()
        }.background(canvas).navigationTitle(store.identity.role == .creator ? "My submissions":"Reviews").searchable(text:$query).refreshable { await store.reload() }
    }
}
struct NewDraftView: View {
    @ObservedObject var store: StudioStore
    @State private var input = DraftInput()
    @State private var created: Submission?
    @State private var saving = false
    @State private var error: String?
    var parents: [ParentChoice] {
        if input.kind == .episode {
            let published = store.library.filter{$0.content_type=="series" && $0.is_published}.map{ParentChoice(id:$0.id,title:$0.title,draft:false)}
            let rows = store.submissions.filter{$0.content_type=="series" && ["draft","pending","approved"].contains($0.status) && $0.movie_id == nil}.map{ParentChoice(id:$0.id,title:$0.title+" (submission)",draft:true)}
            return published+rows
        }
        return store.library.filter{$0.content_type=="movie" && $0.is_published}.map{ParentChoice(id:$0.id,title:$0.title,draft:false)}
    }
    var body: some View {
        Form {
            Section("Content type") {
                GuidedFeature(id: "draft-type", title: "Content type", detail: "Choose the kind of content you intend to create. Series and episode types use different metadata.", instruction: "Choose a different type in the highlighted picker.", token: String(describing: input.kind)) {
                    Picker("Type",selection:$input.kind) { ForEach(ContentKind.allCases) { Text($0.label).tag($0) } }
                }
                if input.kind == .series { Stepper("Seasons: \(input.seasonCount)",value:$input.seasonCount,in:1...100) }
                if input.kind.needsParent {
                    Picker("Parent",selection:$input.parent) { Text("Choose title").tag(Optional<ParentChoice>.none); ForEach(parents) { Text($0.title).tag(Optional($0)) } }
                }
                if input.kind == .episode {
                    Stepper("Season \(input.season)",value:$input.season,in:1...100)
                    Stepper("Episode \(input.episode)",value:$input.episode,in:1...1000)
                    TextField("Episode title",text:$input.episodeTitle)
                }
                if input.kind == .moviePart { Stepper("Part \(input.part)",value:$input.part,in:1...100) }
            }
            Section("Metadata") {
                GuidedFeature(id: "draft-title", title: "Title metadata", detail: "Enter the real title of your movie, series or episode. This only edits your draft until you explicitly save.", instruction: "Enter or change the title in the highlighted field.", token: input.title.isEmpty ? nil : input.title) {
                    TextField("Title",text:$input.title)
                }
                TextField("Producer",text:$input.producer)
                TextField("Synopsis",text:$input.synopsis,axis:.vertical).lineLimit(3...6)
                TextField("Genres (comma separated)",text:$input.genreText)
                TextField("Age rating",text:$input.rating)
                TextField("Content warnings (comma separated)",text:$input.warnings)
            }
            Section("Requested release") {
                Toggle("Request a release date",isOn:$input.schedule)
                if input.schedule { DatePicker("Release date",selection:$input.release,in:Date()...) }
                Text("An administrator confirms the actual publication date.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button { save() } label: { HStack { if saving { ProgressView() }; Text("Create draft & attach files") } }.disabled(saving || input.title.isEmpty || input.producer.isEmpty)
                if let error { Text(error).foregroundStyle(.red).font(.caption) }
            }
        }.navigationTitle("Create content").onChange(of:input.kind){_ in input.parent=nil}
            .sheet(item:$created,onDismiss:{ Task { await store.reload() } }) { row in NavigationStack { SubmissionDetail(store:store,initial:row) } }
    }
    func save() {
        guard !saving else { return }
        saving=true; error=nil
        let draft=input
        Task {
            defer { saving=false }
            do {
                let row=try await store.api.createDraft(draft,identity:store.identity); store.replace(row); created=row; input=DraftInput()
            } catch { self.error=error.localizedDescription }
        }
    }
}
