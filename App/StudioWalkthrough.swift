import SwiftUI

enum StudioWalkthrough {
    static let creator = [
        WalkthroughStep("creator.dashboard","dashboard-opened"),
        WalkthroughStep("creator.my-content","own-content-loaded"),
        WalkthroughStep("creator.create","draft-created"),
        WalkthroughStep("creator.type","type-selected"),
        WalkthroughStep("creator.metadata","metadata-validated"),
        WalkthroughStep("creator.banners","poster-validated","backdrop-validated"),
        WalkthroughStep("creator.video","video-validated"),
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
            SpotlightAnchor(active:appeared && visible && guide.active && !guide.complete && !guide.tipHidden && guide.current?.id==step,completed:false,
                title:"Step \(guide.number) · \(title)",instruction:instruction,skip:{guide.hideTip()},passThroughOutsidePanel:true,skipLabel:"Hide tip",close:{guide.advance()})
        }.onAppear{appeared=true}.onDisappear{appeared=false}
    }
}
extension View {
    func studioSpotlight(_ step:String,when visible:Bool=true,title:String,instruction:String)->some View {
        modifier(StudioHighlight(step:step,visible:visible,title:title,instruction:instruction))
    }
}


struct StudioGuideTip { let title:String;let instruction:String }
func studioGuideTip(_ step:String)->StudioGuideTip {
    switch step {
    case "creator.dashboard": return .init(title:"Your dashboard",instruction:"Tap Refresh dashboard and wait for your Studio metrics.")
    case "creator.my-content": return .init(title:"Your submissions",instruction:"Open Submissions and refresh your drafts and review status. An empty list is okay.")
    case "creator.create": return .init(title:"Start a draft",instruction:"Tap Start a new draft in Create. This only saves the editable form locally.")
    case "creator.type": return .init(title:"Choose content type",instruction:"Choose the intended type and parent title if needed. Tap Confirm content type.")
    case "creator.metadata": return .init(title:"Title details",instruction:"Enter a title, producer, synopsis and genre. Tap Validate title details, or save a genuine edit to an existing draft.")
    case "creator.banners": return .init(title:"Poster and backdrop",instruction:"Open or create your draft. Attach both the portrait poster with title and the landscape backdrop without text.")
    case "creator.video": return .init(title:"Main video",instruction:"Open your saved draft and attach a supported video. Wait for the upload to be confirmed.")
    case "creator.submit": return .init(title:"Submit for review",instruction:"Confirm all required media. Submit a real title only if you intend to send it for review; otherwise skip.")
    case "creator.track-edit": return .init(title:"Track and edit",instruction:"Open Submissions, select a title and save an intentional metadata edit. Skip if there is nothing to edit.")
    case "admin.dashboard": return .init(title:"Admin dashboard",instruction:"Refresh the real admin metrics and wait for them to load.")
    case "admin.content": return .init(title:"Content library",instruction:"Open Library and load the authorized catalogue.")
    case "admin.review": return .init(title:"Inspect a submission",instruction:"Open Reviews and inspect a real title. Skip just this step if the queue is empty.")
    case "admin.preview": return .init(title:"Preview privately",instruction:"Open an authorized submission with a video, play it, then close the player. Skip if no video is available.")
    case "admin.download": return .init(title:"Download for review",instruction:"Download and verify an authorized review video. Skip if there is none.")
    case "admin.decision": return .init(title:"Moderation decision",instruction:"Approve or reject only if you genuinely intend that decision. Never make a real change just to finish guidance.")
    case "admin.publish": return .init(title:"Publication controls",instruction:"Inspect publication controls. Change publication only when appropriate, or skip this step.")
    case "admin.edit": return .init(title:"Edit a title",instruction:"Open a title in Library and save an intentional edit. Skip if nothing needs editing.")
    case "admin.creators": return .init(title:"Creator memberships",instruction:"Open the authorized creator list. No membership changes are required.")
    case "admin.analytics": return .init(title:"Platform analytics",instruction:"Open the audience report and wait for the actual metrics.")
    case "admin.database": return .init(title:"Database management",instruction:"Refresh the live storage chart. This doesn't change data.")
    default: return .init(title:"Interactive guide",instruction:"Follow the highlighted feature or pause and resume whenever you want.")
    }
}
struct StudioGuideBar:View {
    @ObservedObject var guide:WalkthroughCoordinator
    @State private var options=false
    var body:some View {
        if let current=guide.current {
            let tip=studioGuideTip(current.id)
            VStack(alignment:.leading,spacing:5) {
                HStack {
                    Text("GUIDE \(guide.number)/\(guide.total) · \(tip.title)").font(.caption.bold())
                    Spacer()
                    Button("Options"){options=true}.font(.caption.bold()).accessibilityLabel("Guide options")
                }
                ProgressView(value:Double(guide.completedCount+guide.skippedCount),total:Double(max(1,guide.total))).tint(accent)
                Text(guide.paused ? "Paused · your progress is saved." : guide.complete ? "✓ Action completed. Continue to the next step." : tip.instruction)
                    .font(.caption).foregroundStyle(guide.complete && !guide.paused ? Color.green : Color.secondary).lineLimit(3)
                HStack {
                    if guide.paused {Button("Resume"){guide.resume()}.buttonStyle(.borderedProminent)}
                    else if guide.complete {Button("Continue"){guide.advance()}.buttonStyle(.borderedProminent)}
                    else {
                        Button(guide.tipHidden ? "Show tip" : "Find step"){guide.requestFind()}.buttonStyle(.borderedProminent)
                        Button("Pause"){guide.pause()}.buttonStyle(.bordered)
                    }
                }.controlSize(.small)
            }.padding(.horizontal,12).padding(.vertical,8).background(canvas)
                .sheet(isPresented:$options){NavigationStack{StudioGuideOptions(guide:guide)}}
        }
    }
}
struct StudioGuideOptions:View {
    @ObservedObject var guide:WalkthroughCoordinator
    @Environment(\.dismiss) private var dismiss
    @State private var confirmation:String?
    var body:some View {
        List {
            if let step=guide.current {
                Section("Current step") {
                    Text(studioGuideTip(step.id).title).font(.headline)
                    Text(studioGuideTip(step.id).instruction)
                    if guide.paused {Button("Resume saved step"){guide.resume();dismiss()}}
                    else {
                        if guide.complete {Button("Continue"){guide.advance();dismiss()}}
                        else {Button("Find highlighted feature"){guide.requestFind();dismiss()}}
                        Button("Pause & continue later"){guide.pause();dismiss()}
                    }
                    Button("Skip only this step"){confirmation="step"}
                    Button("Skip remaining walkthrough"){confirmation="remaining"}
                }
            }
            Section("Guide progress") {
                Text("\(guide.completedCount) completed · \(guide.skippedCount) skipped")
                ForEach(Array(guide.progress.steps.enumerated()),id:\.element.id) { index,step in
                    VStack(alignment:.leading,spacing:4) {
                        Text("\(index+1). \(studioGuideTip(step.id).title) · \(guide.status(step.id))").font(.subheadline.bold())
                        Text(studioGuideTip(step.id).instruction).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if guide.skippedCount>0 {Button("Resume skipped steps"){guide.retrySkipped();dismiss()}}
                Button("Restart entire guide"){confirmation="restart"}
            }
        }.navigationTitle("Interactive guide").toolbar{ToolbarItem(placement:.cancellationAction){Button("Close"){dismiss()}}}
            .confirmationDialog(confirmation=="restart" ? "Restart the guide?" : confirmation=="remaining" ? "Skip all remaining steps?" : "Skip only this step?",
              isPresented:Binding(get:{confirmation != nil},set:{if !$0{confirmation=nil}}),titleVisibility:.visible) {
                Button("Confirm",role:.destructive) {
                    let action=confirmation;confirmation=nil
                    if action=="restart"{guide.replay()}else if action=="remaining"{guide.skip()}else if action=="step"{guide.skipStep()}
                    dismiss()
                }
                Button("Keep progress",role:.cancel){confirmation=nil}
            } message:{Text("This changes only your tutorial checklist, not any uploaded content.")}
    }
}
