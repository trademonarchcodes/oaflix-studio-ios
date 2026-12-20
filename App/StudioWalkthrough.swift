import SwiftUI

enum StudioWalkthrough {
    static let creator = [
        WalkthroughStep("creator.dashboard","dashboard-opened"),
        WalkthroughStep("creator.my-content","own-content-loaded"),
        WalkthroughStep("creator.create","draft-created"),
        WalkthroughStep("creator.type","type-selected"),
        WalkthroughStep("creator.video","video-validated"),
        WalkthroughStep("creator.banners","poster-validated","backdrop-validated"),
        WalkthroughStep("creator.metadata","metadata-validated"),
        WalkthroughStep("creator.submit","submission-confirmed"),
        WalkthroughStep("creator.track-edit","status-loaded","edit-saved")
    ]
    static let admin = [
        WalkthroughStep("admin.dashboard","dashboard-opened"),
        WalkthroughStep("admin.content","content-loaded"),
        WalkthroughStep("admin.review","submission-loaded"),
        WalkthroughStep("admin.preview","preview-playing"),
        WalkthroughStep("admin.download","download-saved"),
        WalkthroughStep("admin.decision","decision-confirmed"),
        WalkthroughStep("admin.publish","publication-confirmed"),
        WalkthroughStep("admin.edit","edit-saved"),
        WalkthroughStep("admin.creators","creators-loaded"),
        WalkthroughStep("admin.analytics","analytics-loaded"),
        WalkthroughStep("admin.database","database-usage-refreshed")
    ]
}
private struct StudioHighlight:ViewModifier {
    @EnvironmentObject var guide:WalkthroughCoordinator
    @State private var appeared=false
    let step:String;let visible:Bool;let title:String;let instruction:String
    func body(content:Content)->some View {
        content.background {
            SpotlightAnchor(active:appeared && visible && guide.current?.id==step,completed:guide.complete,
                title:"\(guide.number) of \(guide.total) · \(title)",instruction:instruction,skip:{guide.skip()},close:{guide.advance()})
        }.onAppear{appeared=true}.onDisappear{appeared=false}
    }
}
extension View {
    func studioSpotlight(_ step:String,when visible:Bool=true,title:String,instruction:String)->some View {
        modifier(StudioHighlight(step:step,visible:visible,title:title,instruction:instruction))
    }
}

