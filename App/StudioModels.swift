import Foundation
import UniformTypeIdentifiers

enum ContentKind: String, CaseIterable, Codable, Identifiable, Hashable {
    case movie, series, episode, moviePart = "movie_part", animation, shorts = "short_clip", course, sermon
    var id: String { rawValue }
    var label: String {
        switch self {
        case .moviePart: return "Movie part"
        case .shorts: return "Short clips"
        case .course: return "Courses"
        case .series: return "Series"
        case .episode: return "Series episode"
        default: return rawValue.capitalized
        }
    }
    var needsVideo: Bool { self != .series }
    var needsParent: Bool { self == .episode || self == .moviePart }
}
struct Submission: Codable, Identifiable {
    let id: String
    let title: String
    let publisher_id: String
    let producer: String
    let status: String
    let content_type: String
    let synopsis: String?
    let genres: [String]?
    let content_rating: String?
    let content_warnings: [String]?
    let poster_path: String?
    let backdrop_path: String?
    let video_path: String?
    let trailer_path: String?
    let requested_release_at: String?
    let parent_content_id: String?
    let parent_submission_id: String?
    let season_number: Int?
    let episode_number: Int?
    let part_number: Int?
    let season_count: Int?
    let episode_title: String?
    let admin_notes: String?
    let movie_id: String?
    let subtitle_tracks: [CaptionTrack]?
    var editable: Bool { status == "draft" }
}
struct CaptionTrack: Codable { let language: String?; let label: String?; let path: String }
struct PublishedTitle: Decodable, Identifiable {
    let id: String
    let title: String
    let content_type: String
    let is_published: Bool
    let synopsis: String?
    let genres: [String]?
    let poster_path: String?
    let video_path: String?
    let trailer_path: String?
    let submission_id: String?
    let release_date: String?
    let views_count: Int?
    let likes_count: Int?
    let downloads_count: Int?
    var scheduled: Bool { is_published && ReleasePolicy.isFuture(release_date) }
    var publicationLabel: String { !is_published ? "Unpublished" : scheduled ? "Scheduled" : "Published" }
}
enum ReleasePolicy {
    static func date(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let format = ISO8601DateFormatter(); format.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        if let date = format.date(from:raw) { return date }
        format.formatOptions = [.withInternetDateTime]
        return format.date(from:raw)
    }
    static func isFuture(_ raw: String?, now: Date = Date()) -> Bool {
        date(raw).map { $0 > now } ?? false
    }
    static func preferredReleaseAllowed(_ release: Date, now: Date = Date()) -> Bool {
        release >= now.addingTimeInterval(7 * 86400)
    }
    static func savedRequestAllowed(_ raw: String?, now: Date = Date()) -> Bool {
        guard let raw else { return true } // A preferred date is optional in Studio iOS.
        guard let release = date(raw) else { return false }
        return preferredReleaseAllowed(release,now:now)
    }
    static func pickerMinimum(now: Date = Date()) -> Date {
        // A full extra day keeps the seven-day review window during uploads.
        let day = Calendar.current.startOfDay(for: now)
        return Calendar.current.date(byAdding:.day,value:9,to:day) ?? now.addingTimeInterval(8 * 86400)
    }
}
struct StudioNotice: Decodable, Identifiable { let id: String; let title: String; let body: String; let created_at: String; let read_at: String? }
struct TrailerReview: Decodable, Identifiable { let id: String; let title: String; let trailer_path: String; let status: String }
struct StudioCourse: Decodable, Identifiable { let id: String; let title: String; let description: String?; let level: String?; let status: String }
struct ParentChoice: Identifiable, Hashable, Codable { let id: String; let title: String; let draft: Bool }
struct DraftInput:Codable,Equatable {
    var kind: ContentKind = .movie
    var title = ""
    var producer = ""
    var synopsis = ""
    var genreText = ""
    var rating = ""
    var warnings = ""
    var season = 1
    var episode = 1
    var part = 1
    var seasonCount = 1
    var episodeTitle = ""
    var parent: ParentChoice?
    var schedule = false
    var release = ReleasePolicy.pickerMinimum()
    static func tags(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split(separator:",").map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
    func body(owner: String) throws -> [String: Any] {
        guard !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, !producer.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            throw CompanionError.invalid("Title and producer are required.")
        }
        if kind.needsParent && parent == nil { throw CompanionError.invalid("Choose a parent title.") }
        if schedule && !ReleasePolicy.preferredReleaseAllowed(release) { throw CompanionError.invalid("Choose a preferred release date at least seven days ahead.") }
        if let parent, kind == .moviePart && parent.draft { throw CompanionError.invalid("Movie parts require a published parent movie.") }
        var payload: [String: Any] = ["publisher_id":owner,"title":title.trimmingCharacters(in:.whitespacesAndNewlines),"producer":producer.trimmingCharacters(in:.whitespacesAndNewlines),"synopsis":synopsis,"description":synopsis,"genres":Self.tags(genreText),"content_warnings":Self.tags(warnings),"content_type":kind.rawValue,"status":"draft","content_rating":rating.isEmpty ? NSNull() as Any : rating,"requested_release_at":schedule ? ISO8601DateFormatter().string(from:release) as Any : NSNull()]
        if kind == .series { payload["season_count"] = seasonCount }
        if kind == .episode {
            payload["season_number"] = season; payload["episode_number"] = episode
            payload["episode_title"] = episodeTitle.isEmpty ? NSNull() as Any : episodeTitle
        }
        if kind == .moviePart { payload["part_number"] = part }
        if let parent, kind.needsParent { payload[parent.draft ? "parent_submission_id" : "parent_content_id"] = parent.id }
        return payload
    }
}
struct AssetChoice {
    let url: URL
    let mime: String
    let ext: String
    init(url: URL, kind: AssetKind) throws {
        self.url = url
        ext = url.pathExtension.lowercased()
        let types: [String:String] = ["mp4":"video/mp4","mov":"video/quicktime","jpg":"image/jpeg","jpeg":"image/jpeg","png":"image/png","webp":"image/webp","vtt":"text/vtt"]
        guard let mime = types[ext], kind == .subtitle ? mime == "text/vtt" : kind == .poster || kind == .backdrop ? mime.hasPrefix("image/") : mime.hasPrefix("video/") else { throw CompanionError.invalid("Choose a supported \(kind.label.lowercased()) file.") }
        self.mime = mime
    }
}
enum AssetKind: String, CaseIterable { case poster, backdrop, video, trailer, subtitle
    var label: String { self == .video ? "Video" : self == .subtitle ? "WebVTT subtitles" : rawValue.capitalized }
    var types: [UTType] { self == .subtitle ? [.plainText, UTType(filenameExtension:"vtt") ?? .data] : self == .poster || self == .backdrop ? [.image] : [.movie] }
}
