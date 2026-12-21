import SwiftUI
import AVKit
import UniformTypeIdentifiers

struct MediaActions: View {
    @EnvironmentObject private var guide:WalkthroughCoordinator
    var walkthroughVideo = true
    let api: Backend
    let identity: Identity
    let path: String
    var downloadAllowed = false
    @State private var preview: PreviewItem?
    @State private var downloading = false
    @State private var downloaded: URL?
    @State private var error: String?
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Button { open() } label: { Label("Preview video",systemImage:"play.circle.fill") }.disabled(downloading)
                .studioSpotlight("admin.preview",when:walkthroughVideo && preview==nil,title:"Preview video",instruction:"Play the authorized source video and wait for playback.")
            if downloadAllowed {
                if let downloaded {
                    Button { preview=PreviewItem(url:downloaded) } label: { Label("Play downloaded video",systemImage:"play.rectangle") }
                    ShareLink(item:downloaded) { Label("Save or share downloaded video",systemImage:"square.and.arrow.up") }
                        .studioSpotlight("admin.download",when:walkthroughVideo && guide.complete,title:"Download ready",instruction:"The downloaded file passed playback validation.")
                    Button(role:.destructive) { cleanup() } label: { Label("Remove temporary copy",systemImage:"trash") }
                } else {
                    Button { download() } label: { Label(downloading ? "Downloading…" : "Download video",systemImage:"arrow.down.to.line") }.disabled(downloading)
                        .studioSpotlight("admin.download",when:walkthroughVideo,title:"Download video",instruction:"Download and verify the authorized media file.")
                }
            }
            if downloading { ProgressView() }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }.fullScreenCover(item:$preview) { item in URLPreview(url:item.url,trackWalkthrough:walkthroughVideo) }

    }
    func open() {
        error=nil
        Task { do { preview=PreviewItem(url:try await api.media(path,identity:identity)) } catch { self.error=error.localizedDescription } }
    }
    func download() {
        guard !downloading else { return }
        downloading=true; error=nil
        Task {
            defer { downloading=false }
            do {
                guard identity.role == .superAdmin else { throw CompanionError.membership }
                let remote=try await api.media(path,identity:identity)
                let (temp,response)=try await URLSession.shared.download(from:remote)
                defer { try? FileManager.default.removeItem(at:temp) }
                guard let status=(response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else { throw CompanionError.transfer("Download could not be confirmed.") }
                let dir=FileManager.default.temporaryDirectory.appendingPathComponent("studio-review-\(UUID().uuidString)",isDirectory:true)
                try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
                let ext=["mp4","mov","m4v"].contains(remote.pathExtension.lowercased()) ? remote.pathExtension.lowercased():"mp4"
                let file=dir.appendingPathComponent("OAFLIX-review."+ext)
                do {
                    try FileManager.default.moveItem(at:temp,to:file)
                    let asset=AVURLAsset(url:file)
                    let duration=(try await asset.load(.duration)).seconds
                    let tracks=try await asset.loadTracks(withMediaType:.video)
                    guard duration.isFinite,duration>0,!tracks.isEmpty,try await asset.load(.isPlayable) else { throw CompanionError.transfer("The downloaded file is not playable.") }
                    downloaded=file
                    if walkthroughVideo {guide.record("download-saved",step:"admin.download")}
                } catch { try? FileManager.default.removeItem(at:dir); throw error }
            } catch { self.error=error.localizedDescription }
        }
    }
    func cleanup() {
        if let downloaded { try? FileManager.default.removeItem(at:downloaded.deletingLastPathComponent()) }
        downloaded=nil
    }
}
struct SubmissionDetail: View {
    @ObservedObject var store: StudioStore
    @EnvironmentObject private var guide:WalkthroughCoordinator
    @State private var row: Submission
    @State private var kind: AssetKind = .video
    @State private var subtitleLanguage = "en"
    @State private var choosing = false
    @State private var busy = false
    @State private var progress = 0.0
    @State private var note = ""
    @State private var message: String?
    @State private var confirmSubmit = false
    @State private var confirmation: ReviewAction?
    @State private var release = Date().addingTimeInterval(7*86400)
    @State private var preferredRelease = ReleasePolicy.pickerMinimum()
    @State private var edit = false
    @Environment(\.dismiss) private var dismiss
    let showsGuideBar:Bool
    init(store:StudioStore,initial:Submission,showsGuideBar:Bool=false) { self.store=store; self.showsGuideBar=showsGuideBar;_row=State(initialValue:initial) }
    var ownsDraft: Bool { row.publisher_id==store.identity.account.id && row.editable && store.isPublisher }
    var body: some View {
        Form {
            Section {
                Text(row.title).font(.title2.bold())
                    .studioSpotlight("admin.review",when:guide.complete,title:"Review submission",instruction:"The authorized submission details are open.")
                    .studioSpotlight("creator.submit",when:guide.complete,title:"Submission status",instruction:"Your submission was confirmed.")
                    .studioSpotlight("admin.decision",when:guide.complete,title:"Review confirmed",instruction:"Your review decision was confirmed.")
                LabeledContent("Status",value:row.status.capitalized); LabeledContent("Type",value:ContentKind(rawValue:row.content_type)?.label ?? row.content_type)
                LabeledContent("Producer",value:row.producer)
                if let synopsis=row.synopsis,!synopsis.isEmpty { Text(synopsis) }
                if let notes=row.admin_notes,!notes.isEmpty { Text("Review notes: "+notes).font(.caption).foregroundStyle(.secondary) }
                if store.isPublisher && (row.publisher_id == store.identity.account.id || store.identity.role == .superAdmin) {
                    Button("Edit metadata") { edit=true }.disabled(busy)
                        .studioSpotlight("creator.metadata",when:!edit,title:"Metadata",instruction:"Edit the real title description and genres, then save.")
                        .studioSpotlight("creator.track-edit",when:!edit,title:"Track and edit",instruction:"Review the current submission status and make an intentional metadata edit.")
                }
            }
            if ownsDraft {
                Section("Preferred release") {
                    if let date=ReleasePolicy.date(row.requested_release_at) { LabeledContent("Current request",value:date.formatted(date:.abbreviated,time:.shortened)) }
                    else { Text("No preferred release date requested.").foregroundStyle(.secondary) }
                    if !ReleasePolicy.savedRequestAllowed(row.requested_release_at) {
                        Text("This release date is now less than seven days away. Update it or clear the request before submitting. Your uploaded files remain saved.").font(.caption).foregroundStyle(.red)
                    }
                    DatePicker("New preferred date",selection:$preferredRelease,in:ReleasePolicy.pickerMinimum()...)
                    Button("Update preferred date") { savePreferredRelease(preferredRelease) }.disabled(busy)
                    if row.requested_release_at != nil { Button("Clear preferred date") { savePreferredRelease(nil) }.disabled(busy) }
                }
            }
            files
            if store.identity.role == .superAdmin && ["pending","rejected"].contains(row.status) { review }
            if busy { Section { ProgressView(value:progress).tint(accent); Text("Processing…").font(.caption) } }
            if let message { Section { Text(message).font(.callout) } }
        }.safeAreaInset(edge:.top,spacing:0){if showsGuideBar {StudioGuideBar(guide:guide)}}
        .onAppear{
            guide.record("submission-loaded",step:"admin.review")
            guide.record("status-loaded",step:"creator.track-edit")
        }.onChange(of:guide.current?.id) { id in
            if id=="creator.track-edit" {guide.record("status-loaded",step:"creator.track-edit")}
        }.navigationTitle("Submission").navigationBarTitleDisplayMode(.inline)
            .fileImporter(isPresented:$choosing,allowedContentTypes:kind.types,allowsMultipleSelection:false) { result in
                switch result { case .success(let urls): if let url=urls.first { attach(url) }; case .failure(let error): message=error.localizedDescription }
            }
            .confirmationDialog("Send this draft to the review queue?",isPresented:$confirmSubmit,titleVisibility:.visible) {
                Button("Submit for review") { submit() }; Button("Cancel",role:.cancel) {}
            }
            .confirmationDialog(confirmation?.label ?? "Confirm review",isPresented:Binding(get:{confirmation != nil},set:{if !$0{confirmation=nil}}),titleVisibility:.visible) {
                if let action=confirmation { Button(action.label,role:action == .reject ? .destructive:nil){ confirm(action) } }
                Button("Cancel",role:.cancel){confirmation=nil}
            }
            .sheet(isPresented:$edit,onDismiss:{Task{await store.reload()}}) {
                NavigationStack { MetadataEditor(store:store,submission:row.id,movie:nil,initialTitle:row.title,initialSynopsis:row.synopsis ?? "",initialGenres:row.genres?.joined(separator:", ") ?? "") }
            }
    }
    @ViewBuilder var files: some View {
        Section("Media") {
            asset(.poster,existing:row.poster_path)
            asset(.backdrop,existing:row.backdrop_path)
            if row.content_type != "series" {
                asset(.video,existing:row.video_path)
                if let path=row.video_path { MediaActions(api:store.api,identity:store.identity,path:path,downloadAllowed:store.identity.role == .superAdmin) }
                asset(.trailer,existing:row.trailer_path)
                if let path=row.trailer_path { MediaActions(walkthroughVideo:false,api:store.api,identity:store.identity,path:path) }
                if ownsDraft {
                    Picker("Subtitle language",selection:$subtitleLanguage) { Text("English").tag("en");Text("French").tag("fr");Text("Yoruba").tag("yo");Text("Spanish").tag("es") }
                    asset(.subtitle,existing:row.subtitle_tracks?.first(where:{$0.language == subtitleLanguage})?.path)
                }
            }
            if ownsDraft {
                Button("Submit for review") { confirmSubmit=true }.studioSpotlight("creator.submit",when:!guide.complete,title:"Submit for review",instruction:"Submit only content you genuinely intend to send. Confirm the existing review dialog.")
                    .disabled(busy || row.poster_path == nil || row.backdrop_path == nil || (row.content_type != "series" && row.video_path == nil) || !ReleasePolicy.savedRequestAllowed(row.requested_release_at))
            }
        }
    }
    @ViewBuilder var review: some View {
        Section("Administrator review") {
            VStack(alignment:.leading,spacing:12){
            TextField("Review notes / rejection reason",text:$note,axis:.vertical).lineLimit(2...5)
            Button("Approve & publish now") { confirmation = .now }.disabled(busy)
            if row.content_type != "short_clip" {
                DatePicker("Schedule",selection:$release,in:Date()...)
                Button("Approve & schedule release") { confirmation = .schedule }.disabled(busy)
            }
            Button("Reject submission",role:.destructive){ confirmation = .reject }.disabled(busy || note.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            Text("Rejection preserves the source files. The backend controls publication and parent-series release rules.").font(.caption).foregroundStyle(.secondary)
            }.studioSpotlight("admin.decision",when:!guide.complete,title:"Review decision",instruction:"Approve or reject only when you intend to make the real moderation decision. You may skip.")
        }
    }
    func asset(_ type:AssetKind,existing:String?) -> some View {
        HStack {
            Label(type.label,systemImage:existing == nil ? "doc":"checkmark.circle.fill")
            Spacer()
            if ownsDraft {
                Button(existing == nil ? "Attach":"Replace") { kind=type; choosing=true }.buttonStyle(.borderless).disabled(busy)
                    .studioSpotlight("creator.video",when:type == .video,title:"Attach video",instruction:"Choose your real video and wait for the validated upload.")
                    .studioSpotlight("creator.banners",when:type == .poster && !guide.progress.hasEvidence("poster-validated"),title:"Poster artwork",instruction:"Attach the poster image and wait for upload.")
                    .studioSpotlight("creator.banners",when:type == .backdrop && guide.progress.hasEvidence("poster-validated"),title:"Backdrop artwork",instruction:"Attach the landscape backdrop and wait for upload.")
            } else { Text(existing == nil ? "Not attached":"Attached").font(.caption).foregroundStyle(.secondary) }
        }
    }
    func savePreferredRelease(_ date:Date?) {
        guard !busy,ownsDraft else { return }
        if let date,!ReleasePolicy.preferredReleaseAllowed(date) { message="Choose a date at least seven days ahead."; return }
        busy=true;message=nil
        let value:Any = date.map { ISO8601DateFormatter().string(from:$0) as Any } ?? NSNull()
        Task {
            defer { busy=false }
            do {
                row=try await store.api.patchDraft(row.id,changes:["requested_release_at":value],identity:store.identity)
                store.replace(row)
                message="Preferred release request updated. Your media is still attached."
            } catch { message=error.localizedDescription }
        }
    }
    func attach(_ url:URL) {
        busy=true; progress=0; message=nil
        let selected=kind
        let draft=row
        let language=subtitleLanguage
        Task {
            defer { busy=false }
            do {
                let asset=try AssetChoice(url:url,kind:selected)
                let result=try await store.api.upload(asset,kind:selected,draft:draft,identity:store.identity,subtitleLanguage:language,progress:{value in Task{@MainActor in progress=value}})
                row=result; store.replace(result); message="\(selected.label) saved to draft."
                if selected == .video {guide.record("video-validated",step:"creator.video")}
                if selected == .poster {guide.record("poster-validated",step:"creator.banners")}
                if selected == .backdrop {guide.record("backdrop-validated",step:"creator.banners")}
            } catch { message=error.localizedDescription }
        }
    }
    func submit() {
        busy=true; message=nil
        Task {
            defer { busy=false }
            do {
                row=try await store.api.submitForReview(row,identity:store.identity)
                store.replace(row)
                guide.record("submission-confirmed",step:"creator.submit")
                let receipt=StudioSubmissionReceipt(title:row.title)
                dismiss()
                store.submissionReceipt=receipt
            }
            catch { message=error.localizedDescription }
        }
    }
    func confirm(_ action: ReviewAction) {
        confirmation=nil; busy=true; message=nil
        Task {
            defer { busy=false }
            do {
                try await store.api.review(row,approve:action != .reject,release:action == .now ? Date() : action == .schedule ? release:nil,notes:note,identity:store.identity)
                await store.reload()
                if let updated=store.submissions.first(where:{$0.id==row.id}) { row=updated }
                message="Review submitted. Status: \(row.status).";guide.record("decision-confirmed",step:"admin.decision")
            } catch { message=error.localizedDescription }
        }
    }
    enum ReviewAction: String { case now,schedule,reject
        var label:String { switch self { case .now:return "Approve and publish now";case .schedule:return "Approve and schedule";case .reject:return "Reject submission" } }
    }
}
struct MetadataEditor: View {
    @ObservedObject var store: StudioStore
    @EnvironmentObject private var guide:WalkthroughCoordinator
    let submission: String?
    let movie: String?
    @State var initialTitle: String
    @State var initialSynopsis: String
    @State var initialGenres: String
    @State private var busy=false
    @State private var message:String?
    @State private var initialValues:[String]=[]
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Form {
            TextField("Title",text:$initialTitle)
            TextField("Synopsis",text:$initialSynopsis,axis:.vertical).lineLimit(4...8)
            TextField("Genres",text:$initialGenres)
            Button("Save changes") {
                busy=true; Task { defer { busy=false }; do { try await store.api.editMetadata(submission:submission,movie:movie,title:initialTitle,synopsis:initialSynopsis,genres:initialGenres,identity:store.identity); await store.reload(); guide.record("metadata-validated",step:"creator.metadata");guide.record("edit-saved",step:"creator.track-edit");guide.record("edit-saved",step:"admin.edit"); dismiss() } catch { message=error.localizedDescription } }
            }.disabled(busy || initialTitle.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || (["creator.metadata","creator.track-edit","admin.edit"].contains(guide.current?.id ?? "") && initialValues == [initialTitle,initialSynopsis,initialGenres]) || (guide.current?.id=="creator.metadata" && (initialSynopsis.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || initialGenres.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)))
            if let message { Text(message).foregroundStyle(.red) }
        }.onAppear{if initialValues.isEmpty{initialValues=[initialTitle,initialSynopsis,initialGenres]}}.navigationTitle("Edit content").toolbar{ToolbarItem(placement:.cancellationAction){Button("Close"){dismiss()}}}
    }
}
struct LibraryView: View {
    @ObservedObject var store: StudioStore
    @EnvironmentObject private var guide:WalkthroughCoordinator
    @State private var query=""
    var body: some View {
        List {
            if guide.current?.id=="admin.content" {
                Button("Refresh catalogue") {Task{await store.reload();if store.error==nil{guide.record("content-loaded",step:"admin.content")}}}.disabled(store.busy)
                    .studioSpotlight("admin.content",title:"Catalogue management",instruction:"Load real accessible catalogue data.")
            }
            ForEach(store.library.filter{query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)}) { row in
                NavigationLink { LibraryDetail(store:store,initial:row) } label: {
                    VStack(alignment:.leading,spacing:5) { Text(row.title).font(.headline); Text("\(row.content_type) • \(row.publicationLabel)").font(.caption).foregroundStyle(.secondary) }
                }.studioSpotlight("admin.publish",when:row.id==store.library.first?.id,title:"Publication",instruction:"Open a title you intend to publish or unpublish.")
                    .studioSpotlight("admin.edit",when:row.id==store.library.first?.id,title:"Edit content",instruction:"Open a title to edit its metadata.")
            }
        }.navigationTitle("Library").searchable(text:$query).refreshable{await store.reload()}
    }
}
struct LibraryDetail: View {
    @ObservedObject var store: StudioStore
    @EnvironmentObject private var guide:WalkthroughCoordinator
    @State private var row:PublishedTitle
    @State private var confirmValue:Bool?
    @State private var edit=false
    @State private var busy=false
    @State private var message:String?
    init(store:StudioStore,initial:PublishedTitle){self.store=store;_row=State(initialValue:initial)}
    var body:some View {
        Form {
            Section { Text(row.title).font(.title2.bold()); Text(row.synopsis ?? ""); LabeledContent("Publication",value:row.publicationLabel)
                if let date=row.release_date { Text("Release: "+date).font(.caption) }
            }
            Section("Engagement") { LabeledContent("Views",value:String(row.views_count ?? 0));LabeledContent("Likes",value:String(row.likes_count ?? 0));LabeledContent("Downloads",value:String(row.downloads_count ?? 0)) }
            if let path=row.video_path { Section("Video"){MediaActions(api:store.api,identity:store.identity,path:path,downloadAllowed:store.identity.role == .superAdmin)} }
            if let path=row.trailer_path { Section("Trailer"){MediaActions(walkthroughVideo:false,api:store.api,identity:store.identity,path:path)} }
            Section("Manage content") {
                Button("Edit metadata"){edit=true}.studioSpotlight("admin.edit",when:!edit,title:"Edit metadata",instruction:"Edit and save real title metadata.")
                if store.identity.role == .superAdmin {
                    if !row.is_published || row.scheduled { Button("Publish now"){confirmValue=true}.disabled(busy).studioSpotlight("admin.publish",title:"Publish content",instruction:"Confirm publication only if intended. You may skip this guide.") }
                    if row.is_published { Button("Unpublish",role:.destructive){confirmValue=false}.disabled(busy).studioSpotlight("admin.publish",title:"Unpublish content",instruction:"Confirm unpublication only if intended. You may skip this guide.") }
                }
            }
            if let message { Text(message) }
        }.navigationTitle("Content").confirmationDialog(confirmValue == false ? "Unpublish this title? Media will be preserved." : "Publish this approved title now?",isPresented:Binding(get:{confirmValue != nil},set:{if !$0{confirmValue=nil}})){
            if let value=confirmValue { Button(value ? "Publish now":"Unpublish"){publish(value)} }
        }.sheet(isPresented:$edit){NavigationStack{MetadataEditor(store:store,submission:nil,movie:row.id,initialTitle:row.title,initialSynopsis:row.synopsis ?? "",initialGenres:row.genres?.joined(separator:", ") ?? "")}}
    }
    func publish(_ value:Bool){
        confirmValue=nil;busy=true;Task{defer{busy=false};do{try await store.api.publish(row,value:value,identity:store.identity);await store.reload();if let updated=store.library.first(where:{$0.id==row.id}){row=updated};message="Publication request confirmed.";guide.record("publication-confirmed",step:"admin.publish")}catch{message=error.localizedDescription}}
    }
}
