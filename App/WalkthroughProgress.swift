import Foundation

/// Action events must come from successfully completed real controls, not spotlight taps.
/// Keep the snapshot in an account-and-role-specific preference key, not the build number.
struct WalkthroughStep: Equatable {
    let id: String
    let required: Set<String>
    init(_ id: String, _ required: String...) {
        precondition(!required.isEmpty)
        self.id = id; self.required = Set(required)
    }
}

struct WalkthroughSnapshot: Codable, Equatable {
    var completed: Set<String> = []
    var skipped: Set<String> = []
    var evidenceStep: String? = nil
    var evidence: Set<String>? = nil
}

struct WalkthroughProgress {
    let steps: [WalkthroughStep]
    let skippable: Bool
    private(set) var snapshot: WalkthroughSnapshot
    private var evidence: Set<String> = []
    init(steps: [WalkthroughStep], skippable: Bool, snapshot: WalkthroughSnapshot = .init()) {
        precondition(Set(steps.map(\.id)).count == steps.count)
        self.steps = steps; self.skippable = skippable; self.snapshot = snapshot
        if skippable, let step=current, snapshot.evidenceStep == step.id {
            evidence=(snapshot.evidence ?? []).intersection(step.required)
        }
    }
    var current: WalkthroughStep? {
        steps.first { !snapshot.completed.contains($0.id) && !(skippable && snapshot.skipped.contains($0.id)) }
    }
    func hasEvidence(_ action: String) -> Bool { evidence.contains(action) }
    var canContinue: Bool { current.map { $0.required.isSubset(of: evidence) } ?? false }
    @discardableResult mutating func record(stepID: String, successfulAction: String) -> Bool {
        guard let step = current, step.id == stepID, step.required.contains(successfulAction) else { return false }
        evidence.insert(successfulAction)
        if skippable { snapshot.evidenceStep=step.id; snapshot.evidence=evidence }
        return true
    }
    @discardableResult mutating func advance() -> Bool {
        guard canContinue, let step = current else { return false }
        snapshot.completed.insert(step.id); clearEvidence()
        return true
    }
    @discardableResult mutating func skipRemaining() -> Bool {
        guard skippable, current != nil else { return false }
        snapshot.skipped.formUnion(steps.map(\.id).filter { !snapshot.completed.contains($0) })
        clearEvidence()
        return true
    }
    @discardableResult mutating func skipCurrent() -> Bool {
        guard skippable, let step=current else { return false }
        snapshot.skipped.insert(step.id); clearEvidence(); return true
    }
    @discardableResult mutating func retrySkipped() -> Bool {
        guard skippable else { return false }
        let ids=Set(steps.map(\.id))
        guard !snapshot.skipped.isDisjoint(with:ids) else { return false }
        snapshot.skipped.subtract(ids); clearEvidence(); return true
    }
    private mutating func clearEvidence() {
        evidence.removeAll();snapshot.evidenceStep=nil;snapshot.evidence=nil
    }
    mutating func replay() {
        let ids = Set(steps.map(\.id)); snapshot.completed.subtract(ids); snapshot.skipped.subtract(ids); clearEvidence()
    }
}
