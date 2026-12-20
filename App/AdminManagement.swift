import SwiftUI

private struct StudioMember:Decodable,Identifiable {
    let user_id:String
    let role:String
    let status:String
    var id:String {user_id}
}
/// Uses exactly the same membership endpoint and access model as Android Studio.
struct AdminCreatorsView:View {
    @ObservedObject var store:StudioStore
    @EnvironmentObject private var guide:WalkthroughCoordinator
    @State private var members:[StudioMember]=[]
    @State private var loading=false
    @State private var loaded=false
    @State private var error:String?
    var body:some View {
        List {
            Section {
                Button("Refresh creator memberships"){Task{await reload()}}.disabled(loading)
                    .studioSpotlight("admin.creators",when:loaded && guide.complete,title:"Creator management",instruction:"The authorized membership list has loaded.")
                if loading {ProgressView()}
                if let error {Text(error).foregroundStyle(.red)}
                if loaded && members.isEmpty {Text("No memberships returned.")}
            }
            ForEach(members){member in
                VStack(alignment:.leading,spacing:5){
                    Text(member.id==store.identity.account.id ? "Your administrator account":member.id).font(.caption)
                    Text(member.role.replacingOccurrences(of:"_",with:" ").capitalized).font(.headline)
                    Text(member.status.capitalized).foregroundStyle(.secondary)
                }
            }
        }.navigationTitle("Creator management").task{await reload()}.refreshable{await reload()}
    }
    private func reload() async {
        guard !loading,store.identity.role == .superAdmin else{return}
        loading=true;error=nil;defer{loading=false}
        do {
            members=try await store.api.authorizedRequest("/rest/v1/studio_memberships?select=user_id,role,status&order=created_at.desc&limit=100",identity:store.identity,allowed:[.superAdmin])
            loaded=true;guide.record("creators-loaded",step:"admin.creators")
        } catch {self.error=error.localizedDescription}
    }
}
private struct MovieViewEvent:Decodable {let user_id:String?;let movie_id:String?;let created_at:String?}
struct AdminAudienceView:View {
    @ObservedObject var store:StudioStore
    @EnvironmentObject private var guide:WalkthroughCoordinator
    @State private var loaded=false
    @State private var loading=false
    @State private var total=0
    @State private var audience=0
    @State private var titleCount=0
    @State private var message:String?
    var body:some View {
        List {
            Section("Platform audience") {
                LabeledContent("Recorded views",value:loaded ? String(total):"—")
                LabeledContent("Distinct viewer accounts",value:loaded ? String(audience):"—")
                LabeledContent("Titles with recorded views",value:loaded ? String(titleCount):"—")
                if loading {ProgressView()}
                if let message {Text(message).foregroundStyle(.red)}
                Button("Refresh audience analytics"){Task{await reload()}}.disabled(loading)
                    .studioSpotlight("admin.analytics",when:loaded && guide.complete,title:"Platform analytics",instruction:"Real platform view events have been loaded and aggregated.")
            }
        }.navigationTitle("Audience analytics").task{await reload()}.refreshable{await reload()}
    }
    private func reload() async {
        guard !loading,store.identity.role == .superAdmin else{return}
        loading=true;message=nil;defer{loading=false}
        do {
            var offset=0
            var owners=Set<String>()
            var titles=Set<String>()
            let limit=500
            while true {
                try Task.checkCancellation()
                let page:[MovieViewEvent]=try await store.api.authorizedRequest("/rest/v1/movie_views?select=user_id,movie_id,created_at&order=created_at.desc&limit=\(limit)&offset=\(offset)",identity:store.identity,allowed:[.superAdmin])
                for event in page {
                    if let id=event.user_id {owners.insert(id)}
                    if let id=event.movie_id {titles.insert(id)}
                }
                offset+=page.count
                if page.count<limit {break}
            }
            total=offset;audience=owners.count;titleCount=titles.count;loaded=true
            guide.record("analytics-loaded",step:"admin.analytics")
        } catch {message=error.localizedDescription}
    }
}
