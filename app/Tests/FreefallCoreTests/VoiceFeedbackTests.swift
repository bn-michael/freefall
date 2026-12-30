import Foundation
import Testing
@testable import FreefallCore

@Suite struct VoiceFeedbackTests {
    @Test func repliesAreQueuedAndTrimmed() {
        var vf = VoiceFeedback()
        #expect(vf.reply("   \n ") == nil)
        #expect(vf.reply("  Found one result.  ") == VoiceFeedback.Cue(text: "Found one result.", interrupt: false))
    }

    @Test func confirmationsInterruptAndFormatClearly() {
        var vf = VoiceFeedback()
        let req = ConfirmRequest(confirmID: "c1", cmdID: "1", summary: "click \"Delete\"", countdown: 10)
        #expect(vf.confirm(req) == VoiceFeedback.Cue(text: "Please confirm: click \"Delete\"", interrupt: true))

        // Already-prefixed prompts are not double-prefixed.
        #expect(vf.confirm(summary: "Confirm deleting the file") == VoiceFeedback.Cue(text: "Confirm deleting the file", interrupt: true))
        #expect(vf.confirm(summary: "Allow Freefall to drive?") == VoiceFeedback.Cue(text: "Allow Freefall to drive?", interrupt: true))
        #expect(vf.confirm(summary: "   ") == VoiceFeedback.Cue(text: "Confirmation needed.", interrupt: true))
    }

    @Test func errorsInterruptAndUsePlainCompanionNotice() {
        var vf = VoiceFeedback()
        let longTimeout = String(repeating: "x", count: 80)
        #expect(vf.error(code: "timeout", message: longTimeout)
                == VoiceFeedback.Cue(text: "Took too long, so I stopped", interrupt: true))
        #expect(vf.error(code: "instant", message: "No open tab")
                == VoiceFeedback.Cue(text: "No open tab", interrupt: true))
        #expect(vf.error(text: "  Blocked\nfor safety  ")
                == VoiceFeedback.Cue(text: "Blocked for safety", interrupt: true))
        #expect(vf.error(text: "   ") == nil)
    }

    @Test func taskDoneSpeaksOnlyWhenNoReplyOrErrorWasSpoken() {
        var vf = VoiceFeedback()
        // Action-only task: speaks "Done." once.
        #expect(vf.taskUpdated(TaskUpdated(taskID: "t1", state: "active", title: "scroll down")) == nil)
        #expect(vf.taskUpdated(TaskUpdated(taskID: "t1", state: "done", title: "scroll down"))
                == VoiceFeedback.Cue(text: "Done.", interrupt: false))
        // Repeated done for the same task is ignored.
        #expect(vf.taskUpdated(TaskUpdated(taskID: "t1", state: "done", title: "scroll down")) == nil)

        // Task that spoke a say reply: no redundant "Done.".
        #expect(vf.taskUpdated(TaskUpdated(taskID: "t2", state: "active", title: "what time is it")) == nil)
        #expect(vf.reply("It is 5 PM.") == VoiceFeedback.Cue(text: "It is 5 PM.", interrupt: false))
        // Re-sending active for the same task_id keeps the spoken-reply flag.
        #expect(vf.taskUpdated(TaskUpdated(taskID: "t2", state: "active", title: "what time is it")) == nil)
        #expect(vf.taskUpdated(TaskUpdated(taskID: "t2", state: "done", title: "what time is it")) == nil)

        // Task that spoke an error: no "Done." over it.
        #expect(vf.taskUpdated(TaskUpdated(taskID: "t3", state: "active", title: "open app")) == nil)
        #expect(vf.error(code: "timeout", message: String(repeating: "a", count: 60)) != nil)
        #expect(vf.taskUpdated(TaskUpdated(taskID: "t3", state: "done", title: "open app")) == nil)

        // Next silent task speaks "Done." again.
        #expect(vf.taskUpdated(TaskUpdated(taskID: "t4", state: "active", title: "next tab")) == nil)
        #expect(vf.taskUpdated(TaskUpdated(taskID: "t4", state: "done", title: "next tab"))
                == VoiceFeedback.Cue(text: "Done.", interrupt: false))
    }

    @Test func stoppedAndFailedTasksAndResetTurn() {
        var vf = VoiceFeedback()
        #expect(vf.taskUpdated(TaskUpdated(taskID: "t1", state: "active", title: "work")) == nil)
        #expect(vf.taskUpdated(TaskUpdated(taskID: "t1", state: "stopped", title: "work")) == nil)
        #expect(vf.taskUpdated(TaskUpdated(taskID: "t2", state: "failed", title: "work"))
                == VoiceFeedback.Cue(text: "Task failed.", interrupt: true))

        // resetTurn clears prior reply flag so a new action-only completion still speaks.
        #expect(vf.reply("Earlier answer") != nil)
        vf.resetTurn()
        #expect(vf.taskUpdated(TaskUpdated(taskID: "t3", state: "done", title: "scroll"))
                == VoiceFeedback.Cue(text: "Done.", interrupt: false))
    }
}
