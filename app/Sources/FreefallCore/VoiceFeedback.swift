import Foundation

/// Decides what Freefall speaks during a session.
///
/// Only four event kinds produce spoken feedback:
/// 1. Replies (`say` lines)
/// 2. Confirmation requests (urgent: interrupts earlier speech)
/// 3. Errors and safety blocks (urgent: interrupts earlier speech)
/// 4. Task completion ("Done." only when the task did not already speak a
///    `say` reply or an error)
///
/// Individual clicks, keystrokes, and pointer moves are never narrated.
public struct VoiceFeedback: Sendable {
    public struct Cue: Equatable, Sendable {
        public let text: String
        /// True for urgent prompts (confirmation requests, errors) that should
        /// silence any earlier non-urgent speech before speaking.
        public let interrupt: Bool

        public init(text: String, interrupt: Bool = false) {
            self.text = text
            self.interrupt = interrupt
        }
    }

    private var activeTaskID: String?
    private var spokeReplyInTask = false
    private var spokeErrorInTask = false
    private var announcedDoneTaskID: String?

    public init() {}

    /// Reset per-turn speech tracking when the user starts a new request or stops.
    public mutating func resetTurn() {
        spokeReplyInTask = false
        spokeErrorInTask = false
    }

    /// A `say` reply line.
    public mutating func reply(_ text: String) -> Cue? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        spokeReplyInTask = true
        return Cue(text: trimmed, interrupt: false)
    }

    /// A confirmation prompt asking the user to approve an action.
    public mutating func confirm(_ request: ConfirmRequest) -> Cue? {
        confirm(summary: request.summary)
    }

    /// Formats a confirmation summary into a concise spoken prompt.
    public mutating func confirm(summary: String) -> Cue? {
        let clean = Self.collapseWhitespace(summary)
        guard !clean.isEmpty else { return Cue(text: "Confirmation needed.", interrupt: true) }
        let lower = clean.lowercased()
        let alreadyPrompted = lower.hasPrefix("confirm")
            || lower.hasPrefix("please confirm")
            || lower.hasPrefix("allow")
            || lower.hasPrefix("approve")
        return Cue(text: alreadyPrompted ? clean : "Please confirm: \(clean)", interrupt: true)
    }

    /// An `error` event from the brain or client, spoken in plain words.
    public mutating func error(code: String, message: String) -> Cue? {
        error(text: CompanionNotice.error(code: code, message: message).short)
    }

    /// A plain error or safety-block message.
    public mutating func error(text: String) -> Cue? {
        let clean = Self.collapseWhitespace(text)
        guard !clean.isEmpty else { return nil }
        spokeErrorInTask = true
        return Cue(text: clean, interrupt: true)
    }

    /// A `task.updated` lifecycle transition. Speaks "Done." when a task finishes
    /// without an earlier `say` reply or error in that task.
    public mutating func taskUpdated(_ task: TaskUpdated) -> Cue? {
        switch task.state {
        case "active":
            if task.task_id != activeTaskID {
                activeTaskID = task.task_id
                spokeReplyInTask = false
                spokeErrorInTask = false
            }
            return nil
        case "done":
            guard announcedDoneTaskID != task.task_id else { return nil }
            announcedDoneTaskID = task.task_id
            let suppress = spokeReplyInTask || spokeErrorInTask
            activeTaskID = nil
            spokeReplyInTask = false
            spokeErrorInTask = false
            return suppress ? nil : Cue(text: "Done.", interrupt: false)
        case "failed", "error":
            activeTaskID = nil
            spokeReplyInTask = false
            guard !spokeErrorInTask else { return nil }
            spokeErrorInTask = true
            return Cue(text: "Task failed.", interrupt: true)
        case "stopped", "cancelled":
            activeTaskID = nil
            spokeReplyInTask = false
            spokeErrorInTask = false
            return nil
        default:
            return nil
        }
    }

    private static func collapseWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
