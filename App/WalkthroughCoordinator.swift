import SwiftUI

/// The plan uses stable feature IDs: adding a new ID after an update queues
/// only that feature. Never use the build number as a completion key.
@MainActor final class WalkthroughCoordinator: ObservableObject {
    @Published private(set) var progress: WalkthroughProgress
    @Published private(set) var paused=false
    @Published private(set) var tipHidden=false
    @Published private(set) var findRequest=UUID()
    private let key: String
    private let defaults: UserDefaults
    init(account: String, role: String, steps: [WalkthroughStep], skippable: Bool, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        key = "oaflix.walkthrough.v2." + role + "." + account
        let saved = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(WalkthroughSnapshot.self, from: $0) } ?? .init()
        progress = WalkthroughProgress(steps: steps, skippable: skippable, snapshot: saved)
        paused=skippable && defaults.bool(forKey:key+".paused")
    }
    var current: WalkthroughStep? { progress.current }
    var complete: Bool { progress.canContinue }
    var active: Bool { current != nil && !paused }
    var completedCount:Int { progress.steps.filter { progress.snapshot.completed.contains($0.id) }.count }
    var skippedCount:Int { progress.steps.filter { progress.snapshot.skipped.contains($0.id) }.count }
    func status(_ id:String)->String {
        if progress.snapshot.completed.contains(id) {return "Done"}
        if progress.snapshot.skipped.contains(id) {return "Skipped"}
        if current?.id==id {return paused ? "Paused" : complete ? "Ready" : "Current"}
        return "Upcoming"
    }
    var skippable: Bool { progress.skippable }
    var number: Int { progress.steps.firstIndex(where: { $0.id == current?.id }).map { $0 + 1 } ?? progress.steps.count }
    var total: Int { progress.steps.count }

    func record(_ event: String, step: String) {
        var next = progress
        if !next.hasEvidence(event), next.record(stepID: step, successfulAction: event) { progress = next; if skippable {save()} }
    }
    func advance() {
        var next = progress
        if active, next.advance() { tipHidden=false;progress = next; save() }
    }
    func skip() {
        var next = progress
        if next.skipRemaining() { paused=false;tipHidden=false;progress = next; save() }
    }
    func replay() {
        var next = progress
        next.replay();paused=false;tipHidden=false;progress = next;save();requestFind()
    }
    func pause() { guard skippable,active else{return};paused=true;save() }
    func resume() { guard current != nil,paused else{return};paused=false;tipHidden=false;save();requestFind() }
    func hideTip() {tipHidden=true}
    func requestFind() {tipHidden=false;findRequest=UUID()}
    func skipStep() {
        var next=progress
        if next.skipCurrent(){paused=false;tipHidden=false;progress=next;save();requestFind()}
    }
    func retrySkipped() {
        var next=progress
        if next.retrySkipped(){paused=false;tipHidden=false;progress=next;save();requestFind()}
    }
    private func save() {
        if let data = try? JSONEncoder().encode(progress.snapshot) { defaults.set(data, forKey: key) }
        defaults.set(paused,forKey:key+".paused")
    }
}
