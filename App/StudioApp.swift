import SwiftUI
import Combine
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
struct StudioSubmissionReceipt: Identifiable { let id=UUID();let title:String }
@MainActor final class StudioStore: ObservableObject {
    let api: Backend
    let identity: Identity
    let guide: WalkthroughCoordinator
    @Published var submissions: [Submission] = []
    @Published var library: [PublishedTitle] = []
    @Published var notifications: [StudioNotice] = []
    @Published var trailers: [TrailerReview] = []
    @Published var courses: [StudioCourse] = []
    @Published var error: String?
    @Published var busy = false
    @Published var submissionReceipt:StudioSubmissionReceipt?
    init(api: Backend, identity: Identity) {
        self.api=api;self.identity=identity
        guide=WalkthroughCoordinator(account:identity.account.id,role:"studio."+identity.role.rawValue,
            steps:identity.role == .creator ? StudioWalkthrough.creator : identity.role == .superAdmin ? StudioWalkthrough.admin : [],skippable:true)
    }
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
    @State private var selected=0
    @State private var libraryEpoch=0
    @State private var submissionsEpoch=0
    @State private var profileEpoch=0
    private var guide:WalkthroughCoordinator {store.guide}
    private func routeGuide(){
        guard guide.active,!guide.complete,let id=guide.current?.id else{return}
        switch id {
        case "creator.dashboard","admin.dashboard":selected=0
        case "creator.my-content","admin.review":selected=1;submissionsEpoch+=1
        case "creator.create","creator.type","creator.video","creator.banners","creator.metadata","creator.submit":selected=2
        case "creator.track-edit":selected=1;submissionsEpoch+=1
        case "admin.content","admin.publish":selected=3;libraryEpoch+=1
        case "admin.edit":selected=3
        case "admin.preview","admin.download","admin.decision":selected=1
        case "admin.creators","admin.analytics":selected=4;profileEpoch+=1
        case "admin.database":selected=0
        default:break
        }
    }
    init(account: AccountStore, identity: Identity) {
        self.account = account
        _store = StateObject(wrappedValue:StudioStore(api:account.api,identity:identity))
    }
    var body: some View {
        FirstRunGate(account: store.identity.account.id, role: "studio." + store.identity.role.rawValue,
                     guide: guide, onFinish: {
                         selected=0; libraryEpoch+=1; submissionsEpoch+=1; profileEpoch+=1
                     }) {
        TabView(selection:$selected) {
            NavigationStack { StudioHome(store:store) }.tabItem { Label("Home",systemImage:"house.fill") }.tag(0)
            NavigationStack { SubmissionList(store:store) }.id(submissionsEpoch).tabItem { Label(store.identity.role == .creator ? "Submissions":"Reviews",systemImage:"film.stack") }.tag(1)
            if store.isPublisher { NavigationStack { NewDraftView(store:store) }.tabItem { Label("Create",systemImage:"plus.circle.fill") }.tag(2) }
            if store.identity.role != .moderator { NavigationStack { LibraryView(store:store) }.id(libraryEpoch).tabItem { Label("Library",systemImage:"rectangle.stack") }.tag(3) }
            NavigationStack { StudioProfile(store:store,account:account) }.id(profileEpoch).tabItem { Label("Profile",systemImage:"person.crop.circle") }.tag(4)
        }.environmentObject(guide)
            .safeAreaInset(edge:.top,spacing:0) { StudioGuideBar(guide:guide) }
            .task { await store.reload();routeGuide() }
            .onReceive(guide.$progress.map{$0.current?.id}.removeDuplicates()){_ in DispatchQueue.main.async{routeGuide()}}
            .onReceive(guide.$findRequest.dropFirst()){_ in DispatchQueue.main.async{routeGuide()}}
            .onReceive(store.$submissionReceipt.compactMap{$0}.map{$0.id}.removeDuplicates()){_ in
                DispatchQueue.main.async { selected=1;submissionsEpoch+=1 }
            }
            .alert("OAFLIX Studio",isPresented: Binding(get:{ store.error != nil },set:{ if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
        } message: { Text(store.error ?? "") }
        }
    }
}
struct StudioHome: View {
    @ObservedObject var store: StudioStore
    @EnvironmentObject private var guide:WalkthroughCoordinator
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
                if ["creator.dashboard","admin.dashboard"].contains(guide.current?.id ?? "") {
                    Button("Refresh dashboard") {
                        Task { await store.reload(); if store.error==nil,let id=guide.current?.id { guide.record("dashboard-opened",step:id) } }
                    }.disabled(store.busy)
                        .studioSpotlight("creator.dashboard",title:"Dashboard",instruction:"Refresh your real dashboard totals.")
                        .studioSpotlight("admin.dashboard",title:"Admin dashboard",instruction:"Refresh the admin dashboard totals.")
                }
                if store.identity.role == .superAdmin && guide.current?.id == "admin.database" { StudioDatabaseManagement(store:store) }
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:12) {
                    metric("Drafts",store.submissions.filter{$0.status=="draft"}.count,"square.and.pencil")
                    metric("Awaiting review",store.submissions.filter{$0.status=="pending"}.count,"clock")
                    metric("Approved",store.submissions.filter{$0.status=="approved"}.count,"checkmark.seal")
                    metric("Published",store.library.filter(\.is_published).count,"play.rectangle")
                }
                if store.identity.role == .superAdmin && guide.current?.id != "admin.database" { StudioDatabaseManagement(store:store) }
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
    @EnvironmentObject private var guide:WalkthroughCoordinator
    @State private var filter = "All"
    @State private var query = ""
    var filtered: [Submission] {
        store.submissions.filter { (filter=="All" || $0.status==filter.lowercased()) && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)) }
    }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                if let receipt=store.submissionReceipt {
                    Panel {
                        Label("Submission successful",systemImage:"checkmark.circle.fill").font(.headline).foregroundStyle(.green)
                        Text(receipt.title+" was submitted successfully. Track its current review status below.").font(.subheadline)
                        Button("Dismiss"){store.submissionReceipt=nil}.buttonStyle(.bordered)
                    }.accessibilityElement(children:.contain)
                }
                if guide.current?.id=="creator.my-content" {
                    Button("Refresh my submissions"){Task{await store.reload();if store.error==nil{guide.record("own-content-loaded",step:"creator.my-content")}}}
                        .disabled(store.busy)
                        .studioSpotlight("creator.my-content",title:"My submissions",instruction:"Load the actual list of your submissions.")
                }
                GuidedFeature(id: "filter-submissions", title: "Filter submissions", detail: "Status filters narrow the accessible list without altering any submission.", instruction: "Choose a different status in the highlighted picker.", token: filter) {
                    Picker("Status",selection:$filter) { ForEach(["All","Draft","Pending","Approved","Rejected"],id:\.self) { Text($0).tag($0) } }.pickerStyle(.menu)
                }
                if filtered.isEmpty { Text("No matching submissions.").foregroundStyle(.secondary).padding() }
                ForEach(filtered) { row in NavigationLink { SubmissionDetail(store:store,initial:row) } label: { SubmissionRow(row:row) }.buttonStyle(.plain)
                    .studioSpotlight("admin.review",when:row.id==filtered.first?.id && !guide.complete,title:"Review submission",instruction:"Open a real submitted title to inspect it.")
                    .studioSpotlight("admin.preview",when:row.id==filtered.first(where:{$0.video_path != nil})?.id,title:"Find video",instruction:"Open a submission with a video.")
                    .studioSpotlight("admin.download",when:row.id==filtered.first(where:{$0.video_path != nil})?.id,title:"Find video",instruction:"Open a submission with a video to download.")
                    .studioSpotlight("admin.decision",when:row.id==filtered.first(where:{["pending","rejected"].contains($0.status)})?.id,title:"Review queue",instruction:"Open a pending submission you are authorized to review.")
                }
            }.padding()
        }.background(canvas).navigationTitle(store.identity.role == .creator ? "My submissions":"Reviews").searchable(text:$query).refreshable { await store.reload() }
    }
}
struct NewDraftView: View {
    @ObservedObject var store: StudioStore
    @EnvironmentObject private var guide:WalkthroughCoordinator
    @State private var input:DraftInput
    @State private var practiceDraftID:String?
    private var localDraftKey:String {"oaflix.studio.localdraft."+store.identity.account.id}
    private var practiceIDKey:String {"oaflix.studio.guidedDraft."+store.identity.account.id}
    @State private var created: Submission?
    @State private var saving = false
    @State private var error: String?
    init(store:StudioStore) {
        self.store=store
        let key="oaflix.studio.localdraft."+store.identity.account.id
        let saved=UserDefaults.standard.data(forKey:key).flatMap{try? JSONDecoder().decode(DraftInput.self,from:$0)}
        _input=State(initialValue:saved ?? DraftInput())
        _practiceDraftID=State(initialValue:UserDefaults.standard.string(forKey:"oaflix.studio.guidedDraft."+store.identity.account.id))
    }
    private func persistLocalDraft(){
        if let data=try? JSONEncoder().encode(input){UserDefaults.standard.set(data,forKey:localDraftKey)}
    }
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
            if guide.current?.id=="creator.create" {
                Section {
                    Button("Start a new draft") {
                        persistLocalDraft()
                        guide.record("draft-created",step:"creator.create")
                    }.studioSpotlight("creator.create",title:"New draft",instruction:"Start the editable draft form. No submission is sent until you explicitly save and submit.")
                }
            }
            if let id=practiceDraftID, let row=store.submissions.first(where:{$0.id==id}), ["creator.video","creator.banners","creator.metadata","creator.submit","creator.track-edit"].contains(guide.current?.id ?? "") {
                Button("Resume practice draft"){created=row}
                    .studioSpotlight(guide.current?.id ?? "",title:"Resume saved draft",instruction:"Open the actual saved submission to continue this guide.")
            }
            Section("Content type") {
                GuidedFeature(id: "draft-type", title: "Content type", detail: "Choose the kind of content you intend to create. Series and episode types use different metadata.", instruction: "Choose a different type in the highlighted picker.", token: String(describing: input.kind)) {
                    Picker("Type",selection:$input.kind) { ForEach(ContentKind.allCases) { Text($0.label).tag($0) } }.studioSpotlight("creator.type",title:"Content type",instruction:"Choose the content type for the draft. Choose Movie or another type with a video to practise media upload.")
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
                if guide.current?.id=="creator.type" {
                    Button("Confirm content type") {
                        guard !input.kind.needsParent || input.parent != nil else { error="Choose an existing parent title."; return }
                        persistLocalDraft();guide.record("type-selected",step:"creator.type")
                    }.studioSpotlight("creator.type",title:"Confirm content type",instruction:"Choose your type and parent, if required, then confirm.")
                }
            }
            Section("Metadata") {
                if guide.current?.id=="creator.video" && created==nil {
                    Text("Enter the real title and producer, then create the draft to attach your own video. Nothing will be submitted automatically.").font(.caption).foregroundStyle(.secondary)
                }
                GuidedFeature(id: "draft-title", title: "Title metadata", detail: "Enter the real title of your movie, series or episode. This only edits your draft until you explicitly save.", instruction: "Enter or change the title in the highlighted field.", token: input.title.isEmpty ? nil : input.title) {
                    TextField("Title",text:$input.title)
                }
                TextField("Producer",text:$input.producer)
                TextField("Synopsis",text:$input.synopsis,axis:.vertical).lineLimit(3...6)
                TextField("Genres (comma separated)",text:$input.genreText)
                TextField("Age rating",text:$input.rating)
                TextField("Content warnings (comma separated)",text:$input.warnings)
                if guide.current?.id=="creator.metadata" {
                    Button("Validate title details") {
                        guard !input.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                              !input.producer.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                              !input.synopsis.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                              !DraftInput.tags(input.genreText).isEmpty else {error="Enter title, producer, synopsis and at least one genre.";return}
                        persistLocalDraft();guide.record("metadata-validated",step:"creator.metadata")
                    }.studioSpotlight("creator.metadata",title:"Validate title details",instruction:"Fill in title, producer, synopsis and genre above, then validate.")
                }
            }
            Section("Requested release") {
                Toggle("Request a release date",isOn:$input.schedule)
                if input.schedule {
                    DatePicker("Release date",selection:$input.release,in:ReleasePolicy.pickerMinimum()...)
                    if !ReleasePolicy.preferredReleaseAllowed(input.release) { Text("Select a new release date at least seven days ahead.").font(.caption).foregroundStyle(.red) }
                }
                Text("Preferred release dates must be at least seven days ahead. An administrator confirms the actual publication date.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button { save() } label: { HStack { if saving { ProgressView() }; Text("Create draft & attach files") } }.disabled(saving || input.title.isEmpty || input.producer.isEmpty)
                    .studioSpotlight("creator.banners",when:!store.submissions.contains{$0.id==practiceDraftID},title:"Create a draft",instruction:"Save your title before attaching both images.")
                    .studioSpotlight("creator.video",when:!store.submissions.contains{$0.id==practiceDraftID},title:"Create a draft",instruction:"Save your title before attaching the main video.")
                if let error { Text(error).foregroundStyle(.red).font(.caption) }
            }
        }.navigationTitle("Create content").onChange(of:input.kind){_ in input.parent=nil}
            .onChange(of:input.schedule){enabled in
                if enabled && input.release < ReleasePolicy.pickerMinimum() { input.release=ReleasePolicy.pickerMinimum() }
            }
            .onChange(of:input){_ in persistLocalDraft()}
            .sheet(item:$created,onDismiss:{ Task { await store.reload() } }) { row in NavigationStack { SubmissionDetail(store:store,initial:row,showsGuideBar:true) } }
    }
    func save() {
        guard !saving else { return }
        saving=true; error=nil
        let draft=input
        Task {
            defer { saving=false }
            do {
                let row=try await store.api.createDraft(draft,identity:store.identity); store.replace(row); created=row
                if guide.current != nil {practiceDraftID=row.id;UserDefaults.standard.set(row.id,forKey:practiceIDKey)}
                input=DraftInput();UserDefaults.standard.removeObject(forKey:localDraftKey)
            } catch { self.error=error.localizedDescription }
        }
    }
}

