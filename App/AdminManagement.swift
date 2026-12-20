import SwiftUI

struct StudioMember:Decodable,Identifiable {
    let user_id:String
    let role:String
    let status:String
    var id:String {user_id}
}
enum StudioMemberStatus:String,CaseIterable {
    case active, suspended
}
/// Same table and payloads as Android. All mutations re-authorize the signed-in
/// Super Admin, validate target UUIDs and confirm the returned changed row.
extension Backend {
    func saveStudioMember(identity:Identity,target:String,role:StudioRole,status:StudioMemberStatus,adding:Bool) async throws -> StudioMember {
        guard identity.role == .superAdmin, let targetUUID=UUID(uuidString:target),
              let ownerUUID=UUID(uuidString:identity.account.id),targetUUID != ownerUUID else {
            throw CompanionError.invalid("Only Super Admins may manage another existing OAFLIX account.")
        }
        if adding && (role == .superAdmin || status != .active) {
            throw CompanionError.invalid("New memberships must be active Creator or Moderator accounts.")
        }
        let id=targetUUID.uuidString.lowercased()
        var body:[String:Any]=["role":role.rawValue,"status":status.rawValue]
        let path:String
        if adding {
            path="/rest/v1/studio_memberships"
            body["user_id"]=id
            body["created_by"]=identity.account.id
        } else {
            path="/rest/v1/studio_memberships?user_id=eq.\(id)"
        }
        let updated:[StudioMember]=try await authorizedRequest(path,identity:identity,allowed:[.superAdmin],method:adding ? "POST":"PATCH",body:body,prefer:"return=representation")
        guard updated.count == 1, let row=updated.first, UUID(uuidString:row.id)==targetUUID,
              row.role==role.rawValue,row.status==status.rawValue else {
            // Empty result or a mismatched response isn't a successful change.
            throw CompanionError.invalid("No matching membership change was confirmed. Refresh and check the member's access.")
        }
        return row
    }
}
/// Uses the existing membership endpoint and access model, with explicit
/// confirmation and protection of the currently signed-in administrator.
struct AdminCreatorsView:View {
    @ObservedObject var store:StudioStore
    @EnvironmentObject private var guide:WalkthroughCoordinator
    @State private var members:[StudioMember]=[]
    @State private var loading=false
    @State private var loaded=false
    @State private var error:String?
    @State private var selected:StudioMember?
    @State private var adding=false
    var body:some View {
        List {
            Section {
                Button("Add existing OAFLIX account"){adding=true}
                    .disabled(loading || store.identity.role != .superAdmin)
                Button("Refresh creator memberships"){Task{await reload()}}.disabled(loading)
                    .studioSpotlight("admin.creators",when:loaded && guide.complete,title:"Creator management",instruction:"The authorized membership list has loaded. Access changes are optional and always require confirmation.")
                if loading {ProgressView()}
                if let error {Text(error).foregroundStyle(.red)}
                if loaded && members.isEmpty {Text("No memberships returned.")}
            }
            ForEach(members){member in
                VStack(alignment:.leading,spacing:5){
                    Text(isOwn(member) ? "Your administrator account":member.id).font(.caption)
                    Text(member.role.replacingOccurrences(of:"_",with:" ").capitalized).font(.headline)
                    Text(member.status.capitalized).foregroundStyle(.secondary)
                    if isOwn(member) {Text("Your own administrator access is protected.").font(.caption).foregroundStyle(.secondary)}
                    else if StudioRole(rawValue:member.role) != nil && StudioMemberStatus(rawValue:member.status) != nil {
                        Button("Manage access"){selected=member}.disabled(loading || store.identity.role != .superAdmin)
                    }
                }
            }
        }.navigationTitle("Creator management").task{await reload()}.refreshable{await reload()}
            .sheet(item:$selected){member in
                NavigationStack { StudioMemberEditor(store:store,member:member,onSaved:{Task{await reload()}}) }
            }
            .sheet(isPresented:$adding){
                NavigationStack { StudioMemberEditor(store:store,member:nil,onSaved:{Task{await reload()}}) }
            }
    }
    private func isOwn(_ member:StudioMember)->Bool {
        member.id.caseInsensitiveCompare(store.identity.account.id) == .orderedSame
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
private struct StudioMemberEditor:View {
    @ObservedObject var store:StudioStore
    let member:StudioMember?
    let onSaved:()->Void
    @Environment(\.dismiss) private var dismiss
    @State private var id:String
    @State private var role:StudioRole
    @State private var status:StudioMemberStatus
    @State private var confirming=false
    @State private var saving=false
    @State private var error:String?
    init(store:StudioStore,member:StudioMember?,onSaved:@escaping ()->Void) {
        self.store=store;self.member=member;self.onSaved=onSaved
        _id=State(initialValue:member?.id ?? "")
        _role=State(initialValue:member.flatMap{StudioRole(rawValue:$0.role)} ?? .creator)
        _status=State(initialValue:member.flatMap{StudioMemberStatus(rawValue:$0.status)} ?? .active)
    }
    private var adding:Bool {member==nil}
    private var valid:Bool {
        let trimmed=id.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let target=UUID(uuidString:trimmed), let owner=UUID(uuidString:store.identity.account.id),target != owner else{return false}
        return store.identity.role == .superAdmin
    }
    var body:some View {
        Form {
            Section("OAFLIX account") {
                if adding {
                    TextField("Existing OAFLIX user UUID",text:$id).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Text("This grants access to an existing account. It does not create an account or send an invitation.").font(.caption).foregroundStyle(.secondary)
                } else {Text(id).font(.caption)}
            }
            Section("Studio access") {
                Picker("Role",selection:$role) {
                    ForEach(adding ? [.creator,.moderator] : StudioRole.allCases,id:\.self) {value in Text(value.label).tag(value)}
                }
                if !adding {
                    Picker("Status",selection:$status) {
                        ForEach(StudioMemberStatus.allCases,id:\.self){value in Text(value.rawValue.capitalized).tag(value)}
                    }
                }
            }
            Section {
                Button(adding ? "Add member" : "Save access changes"){confirming=true}.disabled(!valid || saving)
                if saving {ProgressView()}
                if let error {Text(error).foregroundStyle(.red)}
            }
        }.disabled(saving).navigationTitle(adding ? "Add Studio member":"Manage access")
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("Cancel"){dismiss()}.disabled(saving)}}
            .interactiveDismissDisabled(saving)
            .confirmationDialog(adding ? "Grant Studio access to this account?" : "Change this account's Studio access?",isPresented:$confirming,titleVisibility:.visible) {
                Button(adding ? "Confirm add" : "Confirm changes",role:status == .suspended ? .destructive : nil){Task{await save()}}
                Button("Cancel",role:.cancel){}
            } message:{Text("Role: \(role.label). Status: \(status.rawValue). These changes affect real account access.")}
    }
    private func save() async {
        guard valid,!saving else{return}
        saving=true;error=nil;defer{saving=false}
        do {
            _=try await store.api.saveStudioMember(identity:store.identity,target:id.trimmingCharacters(in:.whitespacesAndNewlines),role:role,status:status,adding:adding)
            onSaved();dismiss()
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
