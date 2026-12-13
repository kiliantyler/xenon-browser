import AVFoundation
import Combine
import MediaPlayer

/// Speech, the audio session and transport controls have a single owner across all windows.
@MainActor
final class SpokenArticle: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = SpokenArticle()
    private lazy var voice: AVSpeechSynthesizer = {
        let synthesizer = AVSpeechSynthesizer()
        synthesizer.delegate = self
        return synthesizer
    }()
    private var request = UUID()
    private var current: AVSpeechUtterance?
    private var interrupted = false
    private var title = ""
    @Published private(set) var tabID: UUID?
    @Published private(set) var paused = false

    private lazy var controls: Void = {
        let commands = MPRemoteCommandCenter.shared()
        commands.pauseCommand.addTarget { _ in Task { @MainActor in SpokenArticle.shared.pause() }; return .success }
        commands.playCommand.addTarget { _ in Task { @MainActor in SpokenArticle.shared.resume() }; return .success }
        commands.stopCommand.addTarget { _ in Task { @MainActor in SpokenArticle.shared.stop() }; return .success }
        NotificationCenter.default.addObserver(self, selector: #selector(interruption),
            name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance())
    }()

    func play(_ tab: BrowserTab) async {
        stop()
        let token = request
        let url = tab.url
        let text = await tab.articleText()
        guard request == token, tab.url == url, tab.isDisplayedInWindow(), !tab.isPrivateLocked() else { return }
        guard let text, !text.isEmpty else { tab.readerUnavailable = true; return }
        _ = controls
        let audio = AVAudioSession.sharedInstance()
        do {
            try audio.setCategory(.playback, mode: .spokenAudio)
            try audio.setActive(true)
        } catch {
            tab.readerUnavailable = true
            return
        }
        let utterance = AVSpeechUtterance(string: text)
        current = utterance
        tabID = tab.id
        title = tab.isPrivate ? "Private Page" : tab.title
        voice.speak(utterance)
        publish()
    }

    func pause() {
        interrupted = false
        guard current != nil, !paused, voice.pauseSpeaking(at: .immediate) else { return }
        paused = true
        publish()
    }

    func resume() {
        guard current != nil, paused else { return }
        do { try AVAudioSession.sharedInstance().setActive(true) } catch { stop(); return }
        guard voice.continueSpeaking() else { stop(); return }
        paused = false
        publish()
    }

    func stop() {
        request = UUID()
        guard current != nil else { return }
        current = nil
        tabID = nil
        interrupted = false
        paused = false
        voice.stopSpeaking(at: .immediate)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        title = ""
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func publish() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title, MPNowPlayingInfoPropertyPlaybackRate: paused ? 0.0 : 1.0
        ]
    }

    @objc private func interruption(_ note: Notification) {
        guard let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, current != nil else { return }
        if type == AVAudioSession.InterruptionType.began.rawValue {
            guard !paused else { return }
            pause()
            interrupted = true
        } else if interrupted {
            interrupted = false
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            if AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) { resume() }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            if let current, ObjectIdentifier(current) == id { stop() }
        }
    }
}
