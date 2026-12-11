import Foundation

/// The sole owner of notification expiry, hover grace and attention ordering.
public func reduce(state initial: IslandViewState, input: IslandInput, timing: IslandTiming = .init()) -> IslandTransition {
    var state = initial
    var effects: [IslandEffect] = []
    func token() -> UInt64 { state.generation &+= 1; return state.generation }
    func activate(_ event: IslandNotification) {
        state.attention = event
        let id = token(); state.attentionToken = id
        if state.setupMode == .none && state.presentation != .details { state.presentation = .attention }
        effects.append(.attentionExpiry(token: id, after: event.duration ?? timing.attention))
    }
    /// Closing by key or click keeps `hovered`: a pointer resting on the notch has
    /// not arrived again, so it must leave before hover can reopen it. A hidden
    /// surface has nothing under the pointer.
    func releaseHoverIfHidden() {
        if state.presentation == .hidden { state.hovered = false }
    }
    func scheduleExit() {
        let id = token(); state.exitToken = id
        effects.append(.hoverCollapse(token: id, after: timing.hoverExitGrace))
    }
    func advance() {
        if let index = state.queuedNotifications.indices.max(by: {
            state.queuedNotifications[$0].severity.rawValue < state.queuedNotifications[$1].severity.rawValue
        }) {
            activate(state.queuedNotifications.remove(at: index))
        } else {
            state.attention = nil; state.attentionToken = nil
            if state.presentation != .details { state.presentation = state.defaultPresentation }
            if state.presentation == .hidden {
                state.hovered = false; state.dwellToken = nil; state.exitToken = nil
            }
        }
    }
    /// The line lasts through the response and its speech, then for a short linger.
    /// A new recording, a request, Stop or a failure takes the shell back at once.
    func updateAnswerLine() {
        let snapshot = state.snapshot
        let settled = !snapshot.phase.isActive
        // Replaying an old answer aloud is not a new answer.
        if snapshot.phase == .connecting || snapshot.phase == .working { state.answerLineArmed = true }
        let withheld = snapshot.isVoiceDraft || snapshot.requestPrompt != nil ||
            [.awaitingInput, .waiting, .stopping, .interrupted, .failed].contains(snapshot.phase)
        guard state.answerLineArmed, !state.answerLineSpent, !withheld, !snapshot.answerLine.isEmpty else {
            state.answerLine = nil; state.answerLineToken = nil
            // An interaction that ends with nothing to show does not show it later.
            if settled, state.answerLineArmed { state.answerLineSpent = true }
            return
        }
        state.answerLine = snapshot.answerLine
        if !settled { state.answerLineToken = nil }
        else if state.answerLineToken == nil {
            let id = token(); state.answerLineToken = id
            effects.append(.answerLineExpiry(token: id, after: timing.answerLinger))
        }
    }
    switch input {
    case .agent(.snapshotChanged(let snapshot)):
        guard snapshot.revision > state.snapshot.revision else { break }
        if snapshot.id != state.snapshot.id {
            state.attention = nil; state.attentionToken = nil; state.queuedNotifications.removeAll()
            state.seenNotificationIDs.removeAll()
            if state.presentation != .details { state.presentation = .compact }
            state.answerLine = nil; state.answerLineToken = nil
            state.answerLineArmed = false; state.answerLineSpent = false
        }
        state.snapshot = snapshot
        updateAnswerLine()
        // A prompt owns its amber cue. A resolved or superseded prompt cannot
        // keep asking over its receipt or reappear from the notification queue.
        state.queuedNotifications.removeAll { $0.requestID != nil && $0.requestID != snapshot.requestPrompt?.id }
        if let request = state.attention?.requestID, request != snapshot.requestPrompt?.id { advance() }
        if snapshot.microphoneActive || snapshot.phase == .preparingMicrophone {
            // A delayed tool announcement from an overlapping prior operation
            // must not obscure capture preparation or recording. Meaningful failure/input notices
            // retain their explicit priority and producer identity fencing.
            state.queuedNotifications.removeAll { $0.severity == .progress && !$0.requiresAttention }
            if let attention = state.attention, attention.severity == .progress, !attention.requiresAttention {
                state.attention = nil; state.attentionToken = nil
                if state.presentation != .details { state.presentation = state.defaultPresentation }
            }
        }
        if state.presentation == .compact || state.presentation == .hidden ||
            (state.presentation == .attention && state.attention == nil) {
            state.presentation = state.defaultPresentation
        }
    case .agent(.notificationReceived(let event)):
        guard event.interactionID == state.snapshot.id,
              event.requestID == nil || event.requestID == state.snapshot.requestPrompt?.id,
              state.attention?.id != event.id,
              !state.queuedNotifications.contains(where: { $0.id == event.id }),
              !state.seenNotificationIDs.contains(event.id) else { break }
        state.seenNotificationIDs.append(event.id)
        if state.seenNotificationIDs.count > 128 { state.seenNotificationIDs.removeFirst() }
        if state.snapshot.microphoneActive || state.snapshot.phase == .preparingMicrophone, event.severity == .progress, !event.requiresAttention { break }
        if event.severity != .progress { state.queuedNotifications.removeAll { $0.severity == .progress } }
        if let current = state.attention {
            if current.severity.rawValue >= event.severity.rawValue {
                if event.severity == .progress {
                    // Intermediate tool transitions do not accumulate a backlog
                    // or extend the current cue's existing expiry deadline.
                    guard current.severity == .progress else { break }
                    state.queuedNotifications.removeAll { $0.severity == .progress }
                }
                state.queuedNotifications.append(event)
            } else {
                if current.severity != .progress { state.queuedNotifications.append(current) }
                activate(event)
            }
            if state.queuedNotifications.count > 8 { state.queuedNotifications.removeFirst() }
        } else { activate(event) }
    case .interaction(let event):
        switch event {
        case .setupChanged(let mode):
            guard state.setupMode != mode else { break }
            // Waiting on something else keeps the current explanation, tuck and hover.
            if state.setupMode.isWaiting, mode.isWaiting { state.setupMode = mode; break }
            state.setupMode = mode; state.setupToken = nil; state.pinnedByShortcut = false; state.setupPutAway = false
            if mode != .none {
                state.attention = nil; state.attentionToken = nil; state.queuedNotifications.removeAll()
            }
            if mode.isWaiting {
                state.presentation = .details
                let id = token(); state.setupToken = id
                effects.append(.setupTuck(token: id, after: timing.setupTuck))
            } else {
                state.presentation = mode == .required || state.hovered ? .details : state.defaultPresentation
            }
        case .setupTuckDeadlineReached(let id):
            guard state.setupMode.isWaiting, state.setupToken == id else { break }
            state.setupToken = nil
            // The pointer owns an open surface. A waiting setup may tuck
            // it only after the person leaves, using the usual exit grace.
            if !state.hovered, state.exitToken == nil, !state.pinnedByShortcut { state.presentation = state.defaultPresentation }
        case .answerLineDeadlineReached(let id):
            guard state.answerLineToken == id else { break }
            state.answerLineToken = nil; state.answerLine = nil; state.answerLineSpent = true
            if state.presentation == .compact { state.presentation = state.defaultPresentation }
        case .compactSelected:
            if state.setupMode != .none {
                // Selecting setup (the folded notch, the open card, ⌃Space) makes its question the person's again.
                state.setupPutAway = false
                state.presentation = .details
                // Opened without the pointer (VoiceOver, Switch Control): nothing will
                // leave to fold it, so it stays open until it is put away.
                if state.setupMode.isWaiting, !state.hovered {
                    state.pinnedByShortcut = true; state.setupToken = nil; state.exitToken = nil
                }
            } else {
                effects.append(.hostAction(.openConversation))
            }
        case .setupPutAway:
            // It folds now, explanation or not. A pointer resting on the card must
            // leave and come back before hover opens it again.
            guard state.setupMode != .none, state.presentation == .details else { break }
            state.dwellToken = nil; state.exitToken = nil; state.setupToken = nil; state.pinnedByShortcut = false
            if state.setupMode == .required { state.setupPutAway = true }
            state.presentation = state.defaultPresentation
        case .toggleDetails:
            state.dwellToken = nil; state.exitToken = nil
            if state.presentation == .details {
                state.pinnedByShortcut = false
                state.presentation = state.defaultPresentation
                releaseHoverIfHidden()
            } else {
                state.pinnedByShortcut = true
                state.presentation = .details
            }
        case .expandDetails:
            state.dwellToken = nil; state.exitToken = nil
            state.pinnedByShortcut = true
            state.presentation = .details
        case .collapseDetails:
            state.dwellToken = nil; state.exitToken = nil
            state.pinnedByShortcut = false
            if state.presentation == .details { state.presentation = state.defaultPresentation }
            releaseHoverIfHidden()
        case .pointerEntered:
            guard state.presentation != .hidden, !state.hovered else { break }
            state.hovered = true; state.exitToken = nil
            // A setup card held open for a press without the pointer is the
            // pointer's again once the pointer arrives: leaving folds it.
            if state.setupFolds { state.pinnedByShortcut = false }
            let id = token(); state.dwellToken = id
            effects.append(.hoverExpansion(token: id, after: timing.hoverDwell))
        case .pointerExited:
            guard state.hovered else { break }
            state.hovered = false; state.dwellToken = nil
            if !(state.pinnedByShortcut && state.presentation == .details) {
                scheduleExit()
            }
        case .hoverDwellDeadlineReached(let id):
            guard state.hovered, state.presentation != .hidden, state.dwellToken == id else { break }
            state.dwellToken = nil; state.presentation = .details
        case .attentionDeadlineReached(let id):
            guard state.attentionToken == id else { break }
            state.attentionToken = nil
            advance()
        case .hoverGraceDeadlineReached(let id):
            guard !state.hovered, state.exitToken == id else { break }
            state.exitToken = nil
            if state.pinnedByShortcut && state.presentation == .details { break }
            if state.setupMode != .none {
                state.presentation = state.defaultPresentation
                break
            }
            if state.attentionToken != nil { state.presentation = .attention }
            else {
                // Leaving the reader is the only expiry path allowed to close
                // it. A cue expiring while hovered changes the header only.
                state.presentation = state.defaultPresentation
                advance()
            }
        case .actionSelected(let action):
            switch action {
            case .stop: if state.snapshot.canStop { effects.append(.hostAction(action)) }
            case .newConversation:
                if state.snapshot.canNavigate { effects.append(.hostAction(action)) }
            case .settings:
                effects.append(.hostAction(action))
            case .addContext, .history, .clearNotchCommand: effects.append(.hostAction(action))
            case .openConversation: effects.append(.hostAction(action))
            case .copyResponse(let messageID):
                if state.snapshot.lastAnswer?.id == messageID { effects.append(.hostAction(action)) }
            case .copyDraft(let messageID):
                if state.snapshot.messages.contains(where: { $0.id == messageID && $0.draft != nil }) { effects.append(.hostAction(action)) }
            case .focusCanvas(let id):
                if !id.isEmpty { effects.append(.hostAction(action)) }
            case .speakResponse(let messageID):
                if !state.snapshot.isVoiceDraft, !state.snapshot.playbackActive,
                   state.snapshot.lastAnswer?.id == messageID,
                   state.snapshot.lastAnswer?.canSpeak == true { effects.append(.hostAction(action)) }
            case .permissionDetails:
                if state.snapshot.requestPrompt != nil { effects.append(.hostAction(action)) }
            case .permissionDecision(let id, _):
                if state.snapshot.requestPrompt?.id == id { effects.append(.hostAction(action)) }
            }
        case .displayChanged(let kind):
            state.displayKind = kind
            if state.presentation == .hidden || state.presentation == .compact { state.presentation = state.defaultPresentation }
        }
    }
    return .init(state: state, effects: effects)
}
