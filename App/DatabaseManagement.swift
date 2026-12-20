import SwiftUI
import Foundation

struct DatabaseBackupTarget: Decodable, Identifiable {
    let project_ref: String
    let label: String
    let schedule: String
    let last_status: String
    let last_requested_at: String?
    let last_verified_at: String?
    var id: String { project_ref }
    var statusLabel: String {
        switch last_status {
        case "requested": return "Requested · waiting for configured runner"
        case "running": return "Runner processing backup"
        case "snapshot_verified": return "Snapshot transfer verified · restore not tested"
        case "failed": return "Backup failed · check runner"
        default: return "Registered · no verified backup"
        }
    }
}
struct DatabaseStorageSnapshot: Decodable {
    let database_bytes: Int64
    let capacity_bytes: Int64?
    let content_bytes: Int64
    let auth_bytes: Int64
    let storage_metadata_bytes: Int64
    let other_bytes: Int64
    let media_bytes: Int64
    let media_unknown_objects: Int64
    let measured_at: String
    let targets: [DatabaseBackupTarget]
    var segments: [Int64] { [content_bytes,auth_bytes,storage_metadata_bytes,other_bytes] }
    var usage: Double? { capacity_bytes.flatMap { $0 > 0 ? Double(database_bytes) / Double($0) : nil } }
}
enum DatabaseManagementPolicy {
    static let primaryRef = "ucmjkynbsuwvaqtfzrcq"
    static func validRef(_ ref: String) -> Bool {
        ref != primaryRef && ref.range(of:"^[a-z0-9]{20}$",options:.regularExpression) != nil
    }
    static func bytes(_ value: Int64) -> String {
        if value < 1_000 { return "\(value) B" }
        if value < 1_000_000 { return String(format:"%.1f KB",locale:Locale(identifier:"en_US_POSIX"),Double(value)/1_000) }
        if value < 1_000_000_000 { return String(format:"%.1f MB",locale:Locale(identifier:"en_US_POSIX"),Double(value)/1_000_000) }
        return String(format:"%.2f GB",locale:Locale(identifier:"en_US_POSIX"),Double(value)/1_000_000_000)
    }
    static func dashboard(_ ref: String, backups: Bool = false) -> URL? {
        guard ref == primaryRef || validRef(ref) else { return nil }
        return URL(string:"https://supabase.com/dashboard/project/"+ref+(backups ? "/database/backups":""))
    }
}
extension Backend {
    func databaseManagement(_ identity:Identity, action:String = "overview", payload:[String:Any] = [:]) async throws -> DatabaseStorageSnapshot {
        try await authorizedRequest("/rest/v1/rpc/studio_database_management",identity:identity,allowed:[.superAdmin],method:"POST",body:["p_action":action,"p_payload":payload])
    }
}
struct DatabaseStorageRing: View {
    let snapshot:DatabaseStorageSnapshot
    private let colors:[Color] = [accent,.orange,.blue,.gray]
    private var denominator:Double {
        max(1,Double(max(max(snapshot.capacity_bytes ?? 0,snapshot.database_bytes),snapshot.segments.reduce(0,+))))
    }
    private func edge(_ index:Int)->Double {
        min(1,Double(snapshot.segments.prefix(index).reduce(0,+))/denominator)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            ZStack {
                Circle().stroke(Color.gray.opacity(0.22),lineWidth:16)
                ForEach(0..<4,id:\.self) { i in
                    Circle().trim(from:edge(i),to:edge(i+1)).stroke(colors[i],lineWidth:16).rotationEffect(.degrees(-90))
                }
                VStack(spacing:3) {
                    Text(DatabaseManagementPolicy.bytes(snapshot.database_bytes)).font(.title2.bold()).minimumScaleFactor(0.7).lineLimit(1)
                    Text(snapshot.usage.map { String(format:"%.1f%% used",$0*100) } ?? "Database used").font(.caption).foregroundStyle(.secondary)
                }
            }.frame(width:156,height:156).padding(12).frame(maxWidth:.infinity)
                .accessibilityElement(children:.combine)
            if let capacity=snapshot.capacity_bytes {
                Text("Budget: "+DatabaseManagementPolicy.bytes(capacity)+" · Available: "+DatabaseManagementPolicy.bytes(max(0,capacity-snapshot.database_bytes))).font(.subheadline)
                if (snapshot.usage ?? 0)>=0.8 { Label("Over 80% of the configured budget",systemImage:"exclamationmark.triangle.fill").foregroundStyle(.orange).font(.caption) }
            } else { Text("Capacity budget not configured").foregroundStyle(.secondary).font(.caption) }
            ForEach(0..<4,id:\.self) { i in
                HStack {
                    Circle().fill(colors[i]).frame(width:9,height:9)
                    Text(["Application data","Auth data","Storage metadata","System and other"][i]).font(.caption)
                    Spacer()
                    Text(DatabaseManagementPolicy.bytes(snapshot.segments[i])).font(.caption.monospacedDigit())
                }
            }
            Divider()
            Text("Media files (separate): "+DatabaseManagementPolicy.bytes(snapshot.media_bytes)+(snapshot.media_unknown_objects>0 ? " (partial)":"")).font(.subheadline.bold())
            Text("Database size excludes media file contents and is not disk usage.").font(.caption).foregroundStyle(.secondary)
            Text("Measured: "+String(snapshot.measured_at.prefix(19)).replacingOccurrences(of:"T",with:" ")+" UTC").font(.caption2).foregroundStyle(.secondary)
        }
    }
}
struct StudioDatabaseManagement: View {
    @ObservedObject var store:StudioStore
    @EnvironmentObject private var guide:WalkthroughCoordinator
    var detailed:Bool = false
    @State private var snapshot:DatabaseStorageSnapshot?
    @State private var loading=false
    @State private var error:String?
    @State private var showRegister=false
    @State private var showCapacity=false
    @State private var label=""
    @State private var ref=""
    @State private var daily=false
    @State private var capacity=""
    @State private var requestedTarget:DatabaseBackupTarget?
    private var normalizedRef:String {ref.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()}
    var body: some View {
        if store.identity.role == .superAdmin {
            if detailed {
                ScrollView { VStack(alignment:.leading,spacing:16) { storagePanel; destinations }.padding() }
                    .background(canvas).navigationTitle("Database management").task { await load() }.refreshable { await load() }
                    .sheet(isPresented:$showRegister) { registration }
                    .alert("Database capacity budget (MB)",isPresented:$showCapacity) {
                        TextField("MB (blank clears budget)",text:$capacity).keyboardType(.numberPad)
                        Button("Cancel",role:.cancel){}
                        Button("Save") {
                            let trimmed=capacity.trimmingCharacters(in:.whitespaces)
                            if trimmed.isEmpty { Task { await load(action:"capacity",payload:["capacity_bytes":NSNull()]) } }
                            else if let n=Int64(trimmed),n>0,n<=9_000_000_000_000 { Task { await load(action:"capacity",payload:["capacity_bytes":n*1_000_000]) } }
                            else { error="Enter a valid positive capacity." }
                        }
                    } message:{Text("Enter the quota shown in Supabase. This changes the monitoring budget only.")}
                    .confirmationDialog("Request backup snapshot?",isPresented:Binding(get:{requestedTarget != nil},set:{if !$0 {requestedTarget=nil}})) {
                        if let target=requestedTarget { Button("Request backup") { requestedTarget=nil;Task { await load(action:"request",payload:["project_ref":target.project_ref]) } } }
                        Button("Cancel",role:.cancel){requestedTarget=nil}
                    } message:{Text("The configured runner must process the request. Neither database will be switched or overwritten.")}
            } else {
                storagePanel.task { await load() }
            }
        }
    }
    private var storagePanel:some View {
        Panel {
            Text("Database storage").font(.headline)
            if !detailed && guide.current?.id == "admin.database" {
                Button("Refresh live database usage") { Task { await load(userRefresh:true) } }.disabled(loading)
                    .studioSpotlight("admin.database",title:"Database storage",instruction:"Refresh live database usage and inspect the chart. This does not change data.")
            }
            if let snapshot { DatabaseStorageRing(snapshot:snapshot) }
            if loading { ProgressView("Checking database…") }
            if let error { Text(error).foregroundStyle(.red).font(.caption) }
            if detailed {
                Button("Set capacity budget") {
                    capacity=snapshot.flatMap { $0.capacity_bytes }.map { String($0/1_000_000) } ?? ""
                    showCapacity=true
                }.disabled(loading)
            } else {
                NavigationLink { StudioDatabaseManagement(store:store,detailed:true) } label: { Label("Database management",systemImage:"externaldrive.connected.to.line.below").font(.headline) }
            }
            Button("Refresh") { Task { await load() } }.disabled(loading).font(.caption)
        }
    }
    private var destinations:some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Backup destinations").font(.title2.bold())
            Text("Register a separate project. Passwords and keys are configured on a trusted runner, never in the app. Registration does not make a backup.").font(.subheadline).foregroundStyle(.secondary)
            if snapshot?.targets.isEmpty == true { Text("No backup destination registered.").foregroundStyle(.secondary) }
            ForEach(snapshot?.targets ?? []) { target in
                Panel {
                    Text(target.label).font(.headline)
                    Text(target.project_ref).font(.caption.monospaced()).foregroundStyle(.secondary)
                    Text(target.statusLabel).font(.subheadline)
                    Text("Schedule: "+target.schedule.capitalized+" (requires runner)").font(.caption).foregroundStyle(.secondary)
                    if let last=target.last_verified_at { Text("Last verified snapshot: "+String(last.prefix(19)).replacingOccurrences(of:"T",with:" ")+" UTC").font(.caption) }
                    Button("Request backup") { requestedTarget=target }.disabled(loading || ["requested","running"].contains(target.last_status))
                    if let url=DatabaseManagementPolicy.dashboard(target.project_ref) { Link("Open destination dashboard",destination:url) }
                }
            }
            Button { label="";ref="";daily=false;showRegister=true } label: { Label("Add backup database",systemImage:"plus.circle.fill").frame(maxWidth:.infinity) }.buttonStyle(.borderedProminent).disabled(loading)
            if let url=DatabaseManagementPolicy.dashboard(DatabaseManagementPolicy.primaryRef,backups:true) {
                Link("Managed backups & restore",destination:url)
            }
            Text("Recovery requires restoring the database, copying media, reconfiguring Auth and functions, and testing before switching connected apps.").font(.caption).foregroundStyle(.secondary)
        }
    }
    private var registration:some View {
        NavigationStack { Form {
            TextField("Destination label",text:$label)
            TextField("20-character project reference",text:$ref).textInputAutocapitalization(.never).autocorrectionDisabled()
            Toggle("Daily backup (requires runner)",isOn:$daily)
            Text("Use a separate Supabase project that you control. Do not enter connection strings or credentials.").font(.caption)
            Button("Register") {
                let payload:[String:Any]=["project_ref":normalizedRef,"label":label.trimmingCharacters(in:.whitespacesAndNewlines),"schedule":daily ? "daily":"manual"]
                showRegister=false;Task { await load(action:"register",payload:payload) }
            }.disabled(!DatabaseManagementPolicy.validRef(normalizedRef) || label.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || label.count>80 || loading)
        }.navigationTitle("Add backup database").toolbar { ToolbarItem(placement:.cancellationAction){Button("Cancel"){showRegister=false}} } }
    }
    @MainActor private func load(action:String="overview",payload:[String:Any]=[:],userRefresh:Bool=false) async {
        guard store.identity.role == .superAdmin,!loading else {return}
        loading=true;error=nil;defer {loading=false}
        do {
            snapshot=try await store.api.databaseManagement(store.identity,action:action,payload:payload)
            if userRefresh { guide.record("database-usage-refreshed",step:"admin.database") }
        }
        catch { self.error="Could not load or save database management. Check your connection and Super Admin membership." }
    }
}
