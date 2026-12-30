import Foundation
import Testing
@testable import FreefallClient
@testable import FreefallCore

/// Voice output is available and opt-in: off by default, enabled when the user
/// turns spoken replies on in Settings > Voice.
@Suite struct NoVoiceOutputTests {
    final class Box<T> { var value: T; init(_ v: T) { value = v } }

    func session(overlay: OverlayController? = nil, speechEnabled: Bool = true, speakLive: Bool = true) -> (ClientSession, Box<[Envelope]>) {
        var cfg = SessionConfig()
        cfg.mode = .dryRun
        cfg.captureEnabled = false
        cfg.inputTap = false
        cfg.speakLive = speakLive
        cfg.speech = SpeechSettings(enabled: speechEnabled, engine: .openai, voice: "nova")
        cfg.speechKey = { "k" }
        let s = ClientSession(config: cfg, overlay: overlay)
        let sent = Box<[Envelope]>([])
        s.connection.sentTap = { sent.value.append($0) }
        return (s, sent)
    }

    func capabilities(_ create: Envelope) -> [String] {
        guard case .object(let o) = create.data, case .array(let caps) = o["capabilities"] else { return [] }
        return caps.compactMap { if case .string(let c) = $0 { return c } else { return nil } }
    }

    @Test func voiceOutputIsEnabled() {
        #expect(Freefall.voiceOutput)
        #expect(Freefall.capabilities.contains("voice.out"))
    }

    @MainActor @Test(arguments: [false, true])
    func sessionCreateClaimsVoiceOut(withOverlay: Bool) throws {
        let (s, sent) = session(overlay: withOverlay ? OverlayController() : nil)
        s.opened()
        let create = try #require(sent.value.first { $0.type == EventType.sessionCreate })
        let caps = capabilities(create)
        #expect(!caps.isEmpty, "session.create lists capabilities")
        #expect(caps.contains("voice.out"), "\(caps)")
        #expect(caps.contains("live"), "Live stays available")
        #expect(caps.contains("say.stream") == withOverlay, "the say bubble still streams with an overlay")
    }

    @MainActor @Test func speakerIsOptInAndSwappable() {
        let (silent, _) = session(overlay: OverlayController(), speechEnabled: false, speakLive: false)
        #expect(silent.speaker == nil)
        silent.setSpeech(SpeechSettings(enabled: true), key: { "k" })
        #expect(silent.speaker is SystemSpeech)
        silent.setSpeech(SpeechSettings(enabled: false), key: { "k" })
        #expect(silent.speaker == nil)
    }

    @MainActor @Test func liveAsksForVoiceOnlyWhenEnabled() throws {
        let (off, sentOff) = session(speechEnabled: false, speakLive: false)
        #expect(!off.speakLive)
        off.opened()
        off.handle(Envelope(type: EventType.sessionCreated, ts: 0,
                            data: ["session": "s_fake", "brain": "freefall/0.4", "provider": "fake:demo"]))
        off.startLive(provider: "fake:x")
        let startOff = try #require(sentOff.value.first { $0.type == EventType.liveStart })
        #expect((try startOff.encoded()).contains(#""speak":false"#))

        let (on, sentOn) = session(speechEnabled: true, speakLive: true)
        #expect(on.speakLive)
        on.opened()
        on.handle(Envelope(type: EventType.sessionCreated, ts: 0,
                           data: ["session": "s_fake2", "brain": "freefall/0.4", "provider": "fake:demo"]))
        on.startLive(provider: "fake:x")
        let startOn = try #require(sentOn.value.first { $0.type == EventType.liveStart })
        #expect((try startOn.encoded()).contains(#""speak":true"#))
    }

    /// Voice input stays: push to talk still streams PCM and ends with input.audio.end.
    @MainActor @Test func pushToTalkStillSendsTheMicrophone() throws {
        let (s, sent) = session()
        s.opened()
        s.beginTalk()
        let before = s.connection.sentFrames
        s.sendAudio(Data(count: 1920), seq: 1)
        s.sendAudio(Data(count: 1920), seq: 2)
        s.endAudio()
        #expect(s.connection.sentFrames == before + 2)
        #expect(sent.value.contains { $0.type == EventType.inputAudioEnd })
    }
}
