import AVFoundation
import Foundation
import Speech

/// In-app Bangla voice capture for shift adding.
///
/// Siri does not understand Bangla commands, so this is the Bangla
/// path: `SFSpeechRecognizer` with a bn-BD locale, falling back to
/// en-US when Bangla recognition is unavailable on the device.
/// Live partial transcripts, auto-stop after ~2.5s of silence (or on
/// tap), and a hard 30s cap. All state changes are published on the
/// main queue; the audio tap only appends buffers to the request.
///
/// Requires `NSMicrophoneUsageDescription` and
/// `NSSpeechRecognitionUsageDescription` in the app's Info.plist —
/// requesting authorization without them crashes the app.
final class VoiceRecognizer: ObservableObject {

    enum State: Equatable {
        case idle
        case requestingPermission
        case listening
        case error(String)
        case unavailable(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var transcript: String = ""
    /// Locale actually in use ("bn-BD" or the fallback), for display.
    @Published private(set) var localeIdentifier: String = ""

    var isListening: Bool { state == .listening }

    private let audioEngine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var silenceWorkItem: DispatchWorkItem?
    private var capWorkItem: DispatchWorkItem?
    /// True while we are tearing down on purpose, so the recognition
    /// task's cancellation error is not surfaced as a failure.
    private var stoppingIntentionally = false
    private var sessionActive = false

    private static let silenceTimeout: TimeInterval = 2.5
    private static let maxDuration: TimeInterval = 30

    deinit {
        silenceWorkItem?.cancel()
        capWorkItem?.cancel()
        task?.cancel()
        if audioEngine.isRunning {
            audioEngine.inputNode.removeTap(onBus: 0)
            audioEngine.stop()
        }
    }

    // MARK: Public API

    /// Request mic + speech permission, then start listening.
    /// `contextualStrings` (saved workplace names) bias recognition
    /// toward hearing the right workplace.
    func start(contextualStrings: [String] = []) {
        guard state != .listening, state != .requestingPermission else { return }
        transcript = ""
        state = .requestingPermission

        SFSpeechRecognizer.requestAuthorization { [weak self] speechStatus in
            AVAudioApplication.requestRecordPermission { micGranted in
                DispatchQueue.main.async {
                    guard let self else { return }
                    guard speechStatus == .authorized else {
                        self.state = .error(L.t(
                            "Speech recognition is not allowed. Enable it in Settings → Privacy → Speech Recognition.",
                            "ভয়েস চেনার অনুমতি নেই। Settings → Privacy → Speech Recognition থেকে চালু করো।"))
                        return
                    }
                    guard micGranted else {
                        self.state = .error(L.t(
                            "Microphone is not allowed. Enable it in Settings → Privacy → Microphone.",
                            "মাইক্রোফোনের অনুমতি নেই। Settings → Privacy → Microphone থেকে চালু করো।"))
                        return
                    }
                    self.beginListening(contextualStrings: contextualStrings)
                }
            }
        }
    }

    /// Stop listening (tap / silence / cap). The final transcript
    /// stays in `transcript`; observers watch `state` go
    /// `.listening → .idle` to pick it up.
    func stop() {
        guard state == .listening else { return }
        teardown()
        state = .idle
    }

    /// Stop without delivering anything (view dismissed / cancel).
    func cancel() {
        guard state == .listening || state == .requestingPermission else { return }
        teardown()
        state = .idle
    }

    // MARK: Listening

    private func makeRecognizer() -> SFSpeechRecognizer? {
        // Bangla first — this is the whole point of the feature.
        for identifier in ["bn-BD", "bn-IN", "en-US"] {
            if let recognizer = SFSpeechRecognizer(locale: Locale(identifier: identifier)),
               recognizer.isAvailable {
                localeIdentifier = identifier
                return recognizer
            }
        }
        if let recognizer = SFSpeechRecognizer(), recognizer.isAvailable {
            localeIdentifier = recognizer.locale.identifier
            return recognizer
        }
        return nil
    }

    private func beginListening(contextualStrings: [String]) {
        guard let recognizer = makeRecognizer() else {
            state = .unavailable(L.t(
                "Voice recognition is not available right now. Type the shift instead.",
                "এখন ভয়েস চেনা যাচ্ছে না। লিখে যোগ করো।"))
            return
        }
        self.recognizer = recognizer

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .measurement,
                                    options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            sessionActive = true
        } catch {
            state = .error(L.t("Could not start the microphone.",
                               "মাইক্রোফোন চালু করা গেল না।"))
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        // Bangla recognition is server-backed on most devices; do not
        // force on-device or bn-BD may refuse to run at all.
        request.requiresOnDeviceRecognition = false
        if !contextualStrings.isEmpty {
            request.contextualStrings = contextualStrings
        }
        self.request = request
        stoppingIntentionally = false

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.request?.append(buffer)
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            teardown()
            state = .error(L.t("Could not start the microphone.",
                               "মাইক্রোফোন চালু করা গেল না।"))
            return
        }

        state = .listening
        scheduleCap()

        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.state == .listening else { return }
                if let result {
                    self.transcript = result.bestTranscription.formattedString
                    if result.isFinal {
                        self.stop()
                        return
                    }
                    self.scheduleSilenceStop()
                }
                if let error {
                    if self.stoppingIntentionally { return }
                    // A late error after usable speech (common when the
                    // server ends the session) still delivers what we
                    // heard; only a silent failure is an error state.
                    if !self.transcript.trimmingCharacters(in: .whitespaces).isEmpty {
                        self.stop()
                    } else {
                        self.teardown()
                        self.state = .error(Self.message(for: error))
                    }
                }
            }
        }
    }

    // MARK: Timers

    private func scheduleSilenceStop() {
        silenceWorkItem?.cancel()
        guard !transcript.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let item = DispatchWorkItem { [weak self] in
            self?.stop()
        }
        silenceWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.silenceTimeout,
                                      execute: item)
    }

    private func scheduleCap() {
        capWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.stop()
        }
        capWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.maxDuration,
                                      execute: item)
    }

    // MARK: Teardown

    /// Release engine, tap, task, timers and the audio session.
    /// Safe to call repeatedly and from any state.
    private func teardown() {
        stoppingIntentionally = true
        silenceWorkItem?.cancel()
        silenceWorkItem = nil
        capWorkItem?.cancel()
        capWorkItem = nil

        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        recognizer = nil

        if sessionActive {
            sessionActive = false
            try? AVAudioSession.sharedInstance()
                .setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private static func message(for error: Error) -> String {
        let nsError = error as NSError
        // kAFAssistantErrorDomain 203 = no speech detected, 216 = cancelled.
        if nsError.domain == "kAFAssistantErrorDomain", nsError.code == 203 {
            return L.t("Didn't hear anything — try again, a bit closer.",
                       "কিছু শুনতে পাইনি — আরেকবার বলো, একটু কাছে থেকে।")
        }
        return L.t("Voice recognition failed — try again or type it.",
                   "ভয়েস চেনা গেল না — আবার চেষ্টা করো বা লিখে দাও।")
    }
}
