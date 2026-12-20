import Foundation
import AVFoundation

extension Backend {
    static let publishers: Set<StudioRole> = [.creator,.superAdmin]
    static let studioRoles = Set(StudioRole.allCases)
    func submissions(_ identity: Identity) async throws -> [Submission] {
        let scope: String
        if identity.role == .creator { scope = "&publisher_id=eq.\(identity.account.id)" }
        else if identity.role == .moderator {
            struct Assignment: Decodable { let submission_id: String }
            let assignments: [Assignment] = try await authorizedRequest("/rest/v1/studio_submission_assignments?select=submission_id&moderator_id=eq.\(identity.account.id)&limit=500",identity:identity,allowed:[.moderator])
            let ids = assignments.map(\.submission_id).filter { UUID(uuidString:$0) != nil }
            if ids.isEmpty { return [] }
            scope = "&id=in.(\(ids.joined(separator:",")))"
        } else { scope = "" }
        return try await authorizedRequest("/rest/v1/movie_submissions?select=*&archived_at=is.null&order=created_at.desc&limit=200"+scope,identity:identity,allowed:Self.studioRoles)
    }
    func library(_ identity: Identity, submissions: [Submission]) async throws -> [PublishedTitle] {
        guard identity.role != .moderator else { return [] }
        var scope = ""
        if identity.role == .creator {
            let ids = submissions.filter { $0.publisher_id == identity.account.id }.map(\.id)
            guard !ids.isEmpty else { return [] }
            scope = "&submission_id=in.(\(ids.joined(separator:",")))"
        }
        return try await authorizedRequest("/rest/v1/movies?select=id,title,content_type,is_published,synopsis,genres,poster_path,video_path,trailer_path,submission_id,release_date,views_count,likes_count,downloads_count&archived_at=is.null&order=created_at.desc&limit=200"+scope,identity:identity,allowed:Self.publishers)
    }
    func notifications(_ identity: Identity) async throws -> [StudioNotice] {
        try await authorizedRequest("/rest/v1/studio_notifications?select=id,title,body,created_at,read_at&user_id=eq.\(identity.account.id)&order=created_at.desc&limit=100", identity:identity,allowed:Self.studioRoles)
    }
    func markNoticeRead(_ id: String, identity: Identity) async throws {
        guard UUID(uuidString:id) != nil else { throw BackendError.invalidURL }
        try await authorizedWrite("/rest/v1/studio_notifications?id=eq.\(id)&user_id=eq.\(identity.account.id)",identity:identity,allowed:Self.studioRoles,method:"PATCH",body:["read_at":ISO8601DateFormatter().string(from:Date())])
    }
    func courses(_ identity: Identity) async throws -> [StudioCourse] {
        try await authorizedRequest("/rest/v1/studio_courses?select=id,title,description,level,status&order=created_at.desc&limit=100", identity:identity,allowed:Self.studioRoles)
    }
    func trailerReviews(_ identity: Identity) async throws -> [TrailerReview] {
        try await authorizedRequest("/rest/v1/studio_trailer_reviews?select=id,title,trailer_path,status&order=created_at.desc&limit=100",identity:identity,allowed:[.superAdmin])
    }
    func reviewTrailer(_ row: TrailerReview, approve: Bool, identity: Identity) async throws {
        guard UUID(uuidString:row.id) != nil else { throw BackendError.invalidURL }
        try await authorizedWrite("/rest/v1/rpc/studio_review_trailer",identity:identity,allowed:[.superAdmin],body:["p_review_id":row.id,"p_decision":approve ? "approved":"rejected"])
    }
    func createDraft(_ input: DraftInput, identity: Identity) async throws -> Submission {
        let body = try input.body(owner:identity.account.id)
        let rows: [Submission] = try await authorizedRequest("/rest/v1/movie_submissions?select=*",identity:identity,allowed:Self.publishers,method:"POST",body:body,prefer:"return=representation")
        guard let row = rows.first, row.publisher_id == identity.account.id, row.status == "draft" else { throw CompanionError.transfer("The draft was not confirmed. Refresh submissions before retrying.") }
        return row
    }
    func patchDraft(_ id: String, changes: [String:Any], identity: Identity) async throws -> Submission {
        guard UUID(uuidString:id) != nil else { throw BackendError.invalidURL }
        let rows: [Submission] = try await authorizedRequest("/rest/v1/movie_submissions?id=eq.\(id)&publisher_id=eq.\(identity.account.id)&status=eq.draft&archived_at=is.null&select=*",identity:identity,allowed:Self.publishers,method:"PATCH",body:changes,prefer:"return=representation")
        guard let row = rows.first, row.id == id else { throw CompanionError.transfer("The server did not confirm the change. Refresh the draft.") }
        return row
    }
    func submitForReview(_ row: Submission, identity: Identity) async throws -> Submission {
        guard row.publisher_id == identity.account.id, row.status == "draft", row.poster_path != nil, row.backdrop_path != nil, row.content_type == "series" || row.video_path != nil else {
            throw CompanionError.invalid("Save a poster, backdrop and required video before submitting.")
        }
        guard ReleasePolicy.savedRequestAllowed(row.requested_release_at) else {
            throw CompanionError.invalid("Your requested release is less than seven days away. Update or clear it on this draft before submitting.")
        }
        do {
            let result = try await patchDraft(row.id,changes:["status":"pending"],identity:identity)
            guard ["pending","approved","rejected","published"].contains(result.status) else { throw CompanionError.transfer("Review status was not confirmed.") }
            return result
        } catch {
            let verified: [Submission] = (try? await authorizedRequest("/rest/v1/movie_submissions?select=*&id=eq.\(row.id)&publisher_id=eq.\(identity.account.id)",identity:identity,allowed:Self.publishers)) ?? []
            if let confirmed = verified.first, ["pending","approved","rejected","published"].contains(confirmed.status) { return confirmed }
            throw error
        }
    }
    func upload(_ asset: AssetChoice, kind: AssetKind, draft: Submission, identity: Identity, subtitleLanguage: String = "en", progress: @escaping @Sendable (Double) -> Void) async throws -> Submission {
        guard draft.publisher_id == identity.account.id, draft.status == "draft" else { throw CompanionError.membership }
        // The original document is read only. The provider's access is held for the upload.
        let accessed = asset.url.startAccessingSecurityScopedResource()
        defer { if accessed { asset.url.stopAccessingSecurityScopedResource() } }
        let values = try asset.url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
        guard values.isRegularFile == true, (values.fileSize ?? 0) > 0 else { throw CompanionError.invalid("The selected file is empty or cannot be opened.") }
        if kind == .subtitle {
            guard (values.fileSize ?? 0) <= 2 * 1024 * 1024, let text = try? String(contentsOf:asset.url,encoding:.utf8), text.trimmingCharacters(in:.whitespacesAndNewlines).hasPrefix("WEBVTT"), text.contains("-->") else { throw CompanionError.invalid("Select a valid UTF-8 WebVTT file up to 2 MB.") }
        }
        if kind == .video || kind == .trailer {
            let video = AVURLAsset(url:asset.url)
            let tracks = try await video.loadTracks(withMediaType:.video)
            guard let track = tracks.first, (try await video.load(.isPlayable)) else { throw CompanionError.invalid("The selected file is not a playable video.") }
            let natural = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let size = natural.applying(transform)
            if draft.content_type != "short_clip" && abs(size.height) > abs(size.width) { throw CompanionError.invalid("Full-length content must be landscape. Portrait videos are for Shorts.") }
        }
        let auth = try await authorize(identity,allowed:Self.publishers)
        let path = "\(identity.account.id)/studio/\(draft.id)/\(kind.rawValue)-\(UUID().uuidString).\(asset.ext)"
        let encoded = try Self.encodePath(path)
        guard let url = URL(string:base+"/storage/v1/object/oaflix-media/"+encoded) else { throw BackendError.invalidURL }
        var request = URLRequest(url:url,timeoutInterval:3600)
        request.httpMethod = "POST"; request.setValue(key,forHTTPHeaderField:"apikey")
        request.setValue("Bearer "+auth.access_token,forHTTPHeaderField:"Authorization")
        request.setValue(asset.mime,forHTTPHeaderField:"Content-Type"); request.setValue("false",forHTTPHeaderField:"x-upsert")
        let delegate = UploadProgress(report:progress)
        let (_, response) = try await URLSession.shared.upload(for:request,fromFile:asset.url,delegate:delegate)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            throw CompanionError.transfer("File upload failed (\((response as? HTTPURLResponse)?.statusCode ?? 0)). Check storage limits and retry.")
        }
        if kind == .subtitle {
            guard ["en","fr","yo","es"].contains(subtitleLanguage) else { throw CompanionError.invalid("Choose a supported subtitle language.") }
            struct Result: Decodable { let saved: Bool }
            let saved: Result = try await authorizedRequest("/rest/v1/rpc/studio_edit_existing_content",identity:identity,allowed:Self.publishers,method:"POST",body:["p_submission_id":draft.id,"p_movie_id":NSNull(),"p_changes":["subtitle_updates":[["language":subtitleLanguage,"path":path]]]])
            guard saved.saved else { throw CompanionError.transfer("Subtitle could not be confirmed.") }
            let rows: [Submission] = try await authorizedRequest("/rest/v1/movie_submissions?id=eq.\(draft.id)&publisher_id=eq.\(identity.account.id)&select=*",identity:identity,allowed:Self.publishers)
            guard let row=rows.first else { throw CompanionError.transfer("Refresh the draft to confirm the subtitle.") }
            return row
        }
        return try await patchDraft(draft.id,changes:[kind.rawValue+"_path":path],identity:identity)
    }
    func review(_ submission: Submission, approve: Bool, release: Date?, notes: String, identity: Identity) async throws {
        guard ["pending","rejected"].contains(submission.status), approve || !notes.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw CompanionError.invalid("A rejection reason is required.") }
        let releaseValue: Any = approve ? (release.map { ISO8601DateFormatter().string(from:$0) } as Any? ?? NSNull()) : NSNull()
        try await authorizedWrite("/rest/v1/rpc/admin_review_movie_submission",identity:identity,allowed:[.superAdmin],body:["p_submission_id":submission.id,"p_decision":approve ? "approved":"rejected","p_release_at":releaseValue,"p_admin_notes":notes])
    }
    func publish(_ title: PublishedTitle, value: Bool, identity: Identity) async throws {
        try await authorizedWrite("/rest/v1/rpc/admin_set_movie_publication",identity:identity,allowed:[.superAdmin],body:["p_movie_id":title.id,"p_publish":value])
    }
    func editMetadata(submission: String?, movie: String?, title: String, synopsis: String, genres: String, identity: Identity) async throws {
        struct Result: Decodable { let saved: Bool }
        let result: Result = try await authorizedRequest("/rest/v1/rpc/studio_edit_existing_content",identity:identity,allowed:Self.publishers,method:"POST",body:["p_submission_id":submission as Any? ?? NSNull(),"p_movie_id":movie as Any? ?? NSNull(),"p_changes":["title":title,"synopsis":synopsis,"genres":DraftInput.tags(genres)]])
        guard result.saved else { throw CompanionError.transfer("Metadata change was not confirmed.") }
    }
}
private final class UploadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let report: @Sendable (Double) -> Void
    init(report: @escaping @Sendable (Double) -> Void) { self.report = report }
    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,totalBytesSent: Int64,totalBytesExpectedToSend: Int64) {
        if totalBytesExpectedToSend > 0 { report(min(1,Double(totalBytesSent)/Double(totalBytesExpectedToSend))) }
    }
}
