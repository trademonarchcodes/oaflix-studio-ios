import SwiftUI

struct NotificationsView: View {
    @ObservedObject var store: StudioStore
    var body: some View {
        List {
            if store.notifications.isEmpty { Text("No notifications yet.").foregroundStyle(.secondary) }
            ForEach(store.notifications) { row in
                Button {
                    Task { do { try await store.api.markNoticeRead(row.id,identity:store.identity); await store.reload() } catch { store.error=error.localizedDescription } }
                } label: {
                    VStack(alignment:.leading,spacing:8) {
                        HStack { Text(row.title).font(.headline); Spacer();if row.read_at == nil { Circle().fill(accent).frame(width:9,height:9) } }
                        Text(row.body).font(.subheadline).foregroundStyle(.secondary)
                        Text(row.created_at).font(.caption2).foregroundStyle(.secondary)
                    }.padding(.vertical,5)
                }.buttonStyle(.plain)
            }
        }.navigationTitle("Notifications").refreshable { await store.reload() }
    }
}
struct LearnView: View {
    @ObservedObject var store: StudioStore
    var body: some View {
        List {
            if store.courses.isEmpty { Text("No accessible learning courses.").foregroundStyle(.secondary) }
            ForEach(store.courses){ course in
                NavigationLink { CourseDetail(store:store,course:course) } label:{
                    VStack(alignment:.leading,spacing:5){Text(course.title).font(.headline);Text(course.level ?? course.status).font(.caption).foregroundStyle(.secondary)}
                }
            }
        }.navigationTitle("Learn").task{await store.reloadExtras()}.refreshable{await store.reloadExtras()}
    }
}
struct LessonModule:Decodable,Identifiable{let id:String;let title:String;let summary:String?}
struct LearningLesson:Decodable,Identifiable{let id:String;let title:String;let content_type:String?;let duration_minutes:Int?}
struct CourseDetail:View{
    @ObservedObject var store:StudioStore
    let course:StudioCourse
    @State private var modules:[LessonModule]=[]
    @State private var lessons:[String:[LearningLesson]]=[:]
    @State private var error:String?
    var body:some View{
        List{
            Section{Text(course.description ?? "")}
            ForEach(modules){mod in Section(mod.title){if let summary=mod.summary{Text(summary).foregroundStyle(.secondary)};ForEach(lessons[mod.id] ?? []){lesson in VStack(alignment:.leading){Text(lesson.title);Text("\(lesson.content_type ?? "Lesson") • \(lesson.duration_minutes ?? 0) min").font(.caption).foregroundStyle(.secondary)}}}}
            if let error{Text(error).foregroundStyle(.red)}
        }.navigationTitle(course.title).task{
            do{
                modules=try await store.api.authorizedRequest("/rest/v1/studio_course_modules?select=id,title,summary&course_id=eq.\(course.id)&order=position.asc",identity:store.identity,allowed:Backend.studioRoles)
                for mod in modules { lessons[mod.id]=try await store.api.authorizedRequest("/rest/v1/studio_course_lessons?select=id,title,content_type,duration_minutes&module_id=eq.\(mod.id)&order=position.asc",identity:store.identity,allowed:Backend.studioRoles) }
            }catch{self.error=error.localizedDescription}
        }
    }
}
struct TrailerQueue: View {
    @ObservedObject var store:StudioStore
    var body:some View {
        List {
            if store.trailers.isEmpty { Text("No trailer reviews.").foregroundStyle(.secondary) }
            ForEach(store.trailers){row in
                Section(row.title) {
                    Text(row.status.capitalized).font(.caption)
                    MediaActions(api:store.api,identity:store.identity,path:row.trailer_path,downloadAllowed:true)
                    if row.status=="pending" { TrailerReviewButtons(store:store,row:row) }
                }
            }
        }.navigationTitle("Trailer reviews").task{await store.reloadExtras()}.refreshable{await store.reloadExtras()}
    }
}
private struct TrailerReviewButtons:View{
    @ObservedObject var store:StudioStore
    let row:TrailerReview
    @State private var decision:Bool?
    var body:some View{
        Button("Approve trailer"){decision=true}
        Button("Reject trailer",role:.destructive){decision=false}
            .confirmationDialog("Confirm trailer decision",isPresented:Binding(get:{decision != nil},set:{if !$0{decision=nil}})){
                if let decision{Button(decision ? "Approve":"Reject",role:decision ? nil:.destructive){Task{do{try await store.api.reviewTrailer(row,approve:decision,identity:store.identity);await store.reloadExtras()}catch{store.error=error.localizedDescription}}}}
            }
    }
}
struct CreatorMetrics:Decodable {let views:Int?;let plays:Int?;let likes:Int?}
struct StudioAnalyticsView:View{
    @ObservedObject var store:StudioStore
    @State private var metrics:CreatorMetrics?
    @State private var message:String?
    var body:some View{
        List{
            Section("Accessible content"){LabeledContent("Titles loaded",value:String(store.library.count));LabeledContent("Views",value:String(store.library.reduce(0){$0+($1.views_count ?? 0)}));LabeledContent("Likes",value:String(store.library.reduce(0){$0+($1.likes_count ?? 0)}));LabeledContent("Downloads",value:String(store.library.reduce(0){$0+($1.downloads_count ?? 0)}))}
            if let metrics{Section("Creator analytics"){LabeledContent("Views",value:String(metrics.views ?? 0));LabeledContent("Plays",value:String(metrics.plays ?? 0));LabeledContent("Likes",value:String(metrics.likes ?? 0))}}
            if let message{Text(message).font(.caption).foregroundStyle(.secondary)}
        }.navigationTitle("Analytics").task{
            guard store.identity.role == .creator else{return}
            do{metrics=try await store.api.authorizedRequest("/rest/v1/rpc/studio_creator_analytics",identity:store.identity,allowed:[.creator],method:"POST",body:[:])}catch{message=error.localizedDescription}
        }
    }
}
struct StudioProfile: View {
    @EnvironmentObject private var guide:WalkthroughCoordinator
    @ObservedObject var store: StudioStore
    @ObservedObject var account: AccountStore
    @State private var confirming=false
    var body: some View {
        List {
            Section {
                HStack(spacing:13) {
                    Image("Brand").resizable().scaledToFit().frame(width:60,height:60)
                    VStack(alignment:.leading){Text(store.identity.role.label).font(.title3.bold());Text(store.identity.account.email ?? "OAFLIX account").font(.caption).foregroundStyle(.secondary)}
                }
            }
            Section("Studio") {
                NavigationLink { NotificationsView(store:store) } label:{Label("Notifications",systemImage:"bell")}
                if store.identity.role == .superAdmin {
                    NavigationLink { AdminCreatorsView(store:store) } label:{Label("Creator management",systemImage:"person.2")}
                        .studioSpotlight("admin.creators",when:!guide.complete,title:"Creator management",instruction:"Open the authorized Studio membership roster.")
                    NavigationLink { AdminAudienceView(store:store) } label:{Label("Audience analytics",systemImage:"chart.bar")}
                        .studioSpotlight("admin.analytics",when:!guide.complete,title:"Platform analytics",instruction:"Open the platform view-event report.")
                } else {
                    NavigationLink { StudioAnalyticsView(store:store) } label:{Label("Analytics",systemImage:"chart.bar")}
                }
                NavigationLink { LearnView(store:store) } label:{Label("Learn",systemImage:"graduationcap")}
                if store.identity.role == .superAdmin { NavigationLink { TrailerQueue(store:store) } label:{Label("Trailer reviews",systemImage:"film") } }
                Link(destination:URL(string:"https://oaflixstudio.pages.dev")!){Label("Studio website",systemImage:"globe")}
            }
            Section("Help Centre") {
                if store.identity.role != .moderator {
                    if guide.paused { Button("Resume saved walkthrough"){guide.resume()} }
                    NavigationLink {StudioGuideOptions(guide:guide)} label:{Label("Guide progress & options",systemImage:"list.bullet.rectangle")}
                }
                NavigationLink {
                    FeatureHelpCentre(topics: (store.isPublisher ? [
                        ("Create a draft", "Open Create, choose the content type, and enter the real title, producer and metadata. The local Help links highlight the type and title controls."),
                        ("Attach media", "Open a draft, attach required media and review your metadata before submitting. No guide submits automatically.")
                    ] : []) + [
                        ("Submissions and reviews", "Use the status filter to browse only accessible submissions. Inspect the detail before any intentional review decision."),
                        ("Notifications and analytics", "Profile links to accessible notifications, analytics and learning resources."),
                        ("Account access", "Your Studio role determines available screens; help never changes or expands access.")
                    ])
                } label: { Label("Browse feature guides", systemImage: "questionmark.circle") }
            }
            Section("Account & application"){
                LabeledContent("Access",value:"Active membership")
                LabeledContent("Version",value:(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "")+" ("+(Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "")+")")
                Button("Sign out",role:.destructive){confirming=true}
            }
        }.navigationTitle("Profile").confirmationDialog("Sign out of Studio?",isPresented:$confirming){Button("Sign out",role:.destructive){Task{await account.signOut()}}}
    }
}
