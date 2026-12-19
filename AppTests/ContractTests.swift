import XCTest
@testable import OAFLIXStudio

final class ContractTests: XCTestCase {
    func testAllContentTypesAndDraftBody() throws {
        XCTAssertTrue(ContentKind.allCases.contains(.course))
        var input = DraftInput()
        input.kind = .episode; input.title = "Episode"; input.producer = "Creator"
        XCTAssertThrowsError(try input.body(owner:"owner"))
        input.parent = ParentChoice(id:"parent",title:"Series",draft:true)
        let body = try input.body(owner:"owner")
        XCTAssertEqual(body["publisher_id"] as? String,"owner")
        XCTAssertEqual(body["parent_submission_id"] as? String,"parent")
        XCTAssertEqual(body["status"] as? String,"draft")
        XCTAssertNil(body["parent_content_id"])
        XCTAssertEqual(DraftInput.tags("Drama, drama, Action"),["Drama","Action"])
    }
    func testPrivatePathEncoding() throws {
        XCTAssertEqual(try Backend.encodePath("owner/studio/file name.mp4"),"owner/studio/file%20name.mp4")
        XCTAssertThrowsError(try Backend.encodePath("../file"))
        XCTAssertThrowsError(try Backend.encodePath("owner//file"))
    }
    func testMembershipVerifiedUsingAuthenticatedAccount() async throws {
        let id="11111111-1111-4111-8111-111111111111"
        let session=Session(access_token:"fixture",refresh_token:"fixture-refresh",expires_at:Date().timeIntervalSince1970+3600,expires_in:3600,user:Account(id:id,email:"creator@example.invalid"))
        let api=Backend(transport:{request in
            XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Bearer fixture")
            let data:String
            if request.url!.path == "/auth/v1/user" { data="{\"id\":\"\(id)\",\"email\":\"creator@example.invalid\"}" }
            else { XCTAssertTrue(request.url!.query!.contains("user_id=eq.\(id)"));data = #"[{"role":"creator","status":"active"}]"# }
            return (Data(data.utf8),HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:nil)!)
        },initialSession:session,saveSession:{_ in},clearSession:{})
        let identity=try await api.membership()
        XCTAssertEqual(identity.role,.creator)
        do { _=try await api.authorize(identity,allowed:[.superAdmin]);XCTFail("Creator must not be authorized as administrator") } catch {}
    }
    func testAppIdentity() {
        XCTAssertEqual(Bundle.main.bundleIdentifier,"com.devlyon.oaflix.studio.ios")
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String,"OAFLIX Studio")
    }
}
