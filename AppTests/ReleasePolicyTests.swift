import XCTest
@testable import OAFLIXStudio
final class ReleasePolicyTests:XCTestCase{
    func testScheduledAndReleasedDates(){
        let now=ISO8601DateFormatter().date(from:"2026-12-19T00:00:00Z")!
        XCTAssertTrue(ReleasePolicy.isFuture("2026-12-20T00:00:00.000Z",now:now))
        XCTAssertFalse(ReleasePolicy.isFuture("2026-12-18T00:00:00Z",now:now))
        XCTAssertFalse(ReleasePolicy.isFuture(nil,now:now))
    }
    func testPreferredReleaseRequiresSevenDaysButMayBeUnset(){
        let now=ISO8601DateFormatter().date(from:"2026-12-20T23:15:00Z")!
        XCTAssertFalse(ReleasePolicy.savedRequestAllowed("2026-12-22T12:00:00+01:00",now:now))
        XCTAssertFalse(ReleasePolicy.savedRequestAllowed("2026-12-27T12:00:00+01:00",now:now))
        XCTAssertTrue(ReleasePolicy.savedRequestAllowed("2026-12-29T12:00:00+01:00",now:now))
        XCTAssertTrue(ReleasePolicy.savedRequestAllowed(nil,now:now))
    }
    func testMetadataEditOnlySendsServerAllowedKeys() async throws {
        let id="11111111-1111-4111-8111-111111111111"
        let session=Session(access_token:"fixture",refresh_token:"fixture-refresh",expires_at:Date().timeIntervalSince1970+3600,expires_in:3600,user:Account(id:id,email:nil))
        let api=Backend(transport:{request in
            let path=request.url!.path
            let data:String
            if path=="/auth/v1/user"{data="{\"id\":\"\(id)\"}"}
            else if path=="/rest/v1/studio_memberships"{data = #"[{"role":"creator","status":"active"}]"#}
            else{
                XCTAssertEqual(path,"/rest/v1/rpc/studio_edit_existing_content")
                let body=try JSONSerialization.jsonObject(with:request.httpBody!) as! [String:Any]
                let changes=body["p_changes"] as! [String:Any]
                XCTAssertEqual(Set(changes.keys),Set(["title","synopsis","genres"]))
                data = #"{"saved":true}"#
            }
            return(Data(data.utf8),HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:nil)!)
        },initialSession:session,saveSession:{_ in},clearSession:{})
        let identity=try await api.membership()
        try await api.editMetadata(submission:"22222222-2222-4222-8222-222222222222",movie:nil,title:"Title",synopsis:"Synopsis",genres:"Drama",identity:identity)
    }
}
