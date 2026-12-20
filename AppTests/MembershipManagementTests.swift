import XCTest
@testable import OAFLIXStudio

final class MembershipManagementTests:XCTestCase {
    let admin="11111111-1111-4111-8111-111111111111"
    let member="22222222-2222-4222-8222-222222222222"
    private func fixture(role:StudioRole = .superAdmin,empty:Bool=false)->(Backend,Identity) {
        let admin=self.admin, member=self.member
        let account=Account(id:admin,email:"admin@example.invalid")
        let session=Session(access_token:"fixture",refresh_token:"fixture-refresh",expires_at:Date().timeIntervalSince1970+3600,expires_in:3600,user:account)
        let api=Backend(transport:{request in
            XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Bearer fixture")
            let data:String
            if request.url!.path=="/auth/v1/user" {
                data="{\"id\":\"\(admin)\"}"
            } else if request.httpMethod=="GET" {
                XCTAssertTrue(request.url!.query!.contains("user_id=eq.\(admin)"))
                data="[{\"role\":\"\(role.rawValue)\",\"status\":\"active\"}]"
            } else {
                XCTAssertEqual(role,.superAdmin)
                XCTAssertEqual(request.url!.path,"/rest/v1/studio_memberships")
                XCTAssertEqual(request.value(forHTTPHeaderField:"Prefer"),"return=representation")
                let body=try JSONSerialization.jsonObject(with:try XCTUnwrap(request.httpBody)) as! [String:Any]
                if request.httpMethod=="POST" {
                    XCTAssertEqual(body["user_id"] as? String,member)
                    XCTAssertEqual(body["created_by"] as? String,admin)
                    XCTAssertEqual(body["role"] as? String,"creator")
                    XCTAssertEqual(body["status"] as? String,"active")
                    data="[{\"user_id\":\"\(member)\",\"role\":\"creator\",\"status\":\"active\"}]"
                } else {
                    XCTAssertEqual(request.httpMethod,"PATCH")
                    XCTAssertTrue(request.url!.query!.contains("user_id=eq.\(member)"))
                    XCTAssertEqual(body["role"] as? String,"moderator")
                    XCTAssertEqual(body["status"] as? String,"suspended")
                    data=empty ? "[]" : "[{\"user_id\":\"\(member)\",\"role\":\"moderator\",\"status\":\"suspended\"}]"
                }
            }
            return (Data(data.utf8),HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:nil)!)
        },initialSession:session,saveSession:{_ in},clearSession:{})
        return (api,Identity(account:account,role:role))
    }
    func testAuthorizedAddAndUpdateReturnChangedMembership() async throws {
        let (api,identity)=fixture()
        let added=try await api.saveStudioMember(identity:identity,target:member,role:.creator,status:.active,adding:true)
        XCTAssertEqual(added.id,member)
        let updated=try await api.saveStudioMember(identity:identity,target:member,role:.moderator,status:.suspended,adding:false)
        XCTAssertEqual(updated.status,"suspended")
    }
    func testRejectsOwnAccountInvalidUUIDNonAdminAndUnconfirmedUpdate() async throws {
        let (api,identity)=fixture(empty:true)
        for target in [admin,"invalid"] {
            do{_=try await api.saveStudioMember(identity:identity,target:target,role:.creator,status:.suspended,adding:false);XCTFail("Invalid target") }catch{}
        }
        do{_=try await api.saveStudioMember(identity:identity,target:member,role:.superAdmin,status:.active,adding:true);XCTFail("Cannot add Super Admin directly")}catch{}
        do{_=try await api.saveStudioMember(identity:identity,target:member,role:.moderator,status:.suspended,adding:false);XCTFail("Empty response is not successful")}catch{}
        let (moderator,user)=fixture(role:.moderator)
        do{_=try await moderator.saveStudioMember(identity:user,target:member,role:.moderator,status:.suspended,adding:false);XCTFail("Moderator cannot change membership")}catch{}
    }
}
