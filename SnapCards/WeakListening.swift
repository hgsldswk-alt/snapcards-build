import AVFoundation
import Combine
import NaturalLanguage

enum WeakLanguage: String, CaseIterable {
    case automatic = "auto", chinese = "zh-CN", english = "en-US", japanese = "ja-JP"
    var title: String {
        switch self {
        case .automatic: return L("自动识别")
        case .chinese: return L("普通话")
        case .english: return L("英语")
        case .japanese: return L("日语")
        }
    }

    func resolved(_ text: String) -> Self {
        guard self == .automatic else { return self }
        if text.range(of: "[ぁ-ヿ]", options: .regularExpression) != nil { return .japanese }
        if NLLanguageRecognizer.dominantLanguage(for: text) == .japanese { return .japanese }
        if text.range(of: "[一-鿿]", options: .regularExpression) != nil { return .chinese }
        return .english
    }

    func installed(in voices: [AVSpeechSynthesisVoice]) -> AVSpeechSynthesisVoice? {
        let safe = voices.filter {
            $0.identifier.hasPrefix("com.apple.") && $0.quality == .default &&
            !$0.voiceTraits.contains(.isPersonalVoice) && !$0.voiceTraits.contains(.isNoveltyVoice)
        }
        if let exact = safe.first(where: { $0.language == rawValue }) { return exact }
        if self == .english { return safe.first(where: { $0.language.hasPrefix("en-") }) }
        return nil
    }
}

struct WeakLine: Equatable {
    let cardID: UUID
    let text: String
    let language: WeakLanguage
    let pause: Double

    static func plan(_ deck: Deck, front: WeakLanguage, back: WeakLanguage) -> [WeakLine] {
        let cards = deck.speakingCards(retryOnly: true)
        return cards.enumerated().flatMap { index, card in
            [WeakLine(cardID: card.id, text: card.front, language: front.resolved(card.front), pause: 2),
             WeakLine(cardID: card.id, text: card.back, language: back.resolved(card.back),
                      pause: index + 1 == cards.count ? 0 : 1)]
        }
    }
}

@MainActor
final class WeakListening: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    enum Mode { case idle, playing, paused, rendering }
    @Published private(set) var mode = Mode.idle
    @Published private(set) var position = 0
    @Published private(set) var note: String?
    @Published var file: WeakAudioFile?
    private var plan: [WeakLine] = []
    private var voices: [WeakLanguage: AVSpeechSynthesisVoice] = [:]
    private var engine: AVSpeechSynthesizer?
    private var wave: WeakWave?
    private var watchdog: Task<Void, Never>?
    private var delay: Task<Void, Never>?
    private var waitingForNext = false
    private var generation = UUID()

    func stop(reset: Bool = true) {
        generation = UUID()
        watchdog?.cancel(); watchdog = nil
        delay?.cancel(); delay = nil; waitingForNext = false
        engine?.delegate = nil
        engine?.stopSpeaking(at: .immediate)
        engine = nil
        wave?.discard(); wave = nil
        plan = []; voices = [:]; file = nil; note = nil
        mode = .idle
        if reset { position = 0 }
    }

    func start(_ lines: [WeakLine], at card: Int = 0, export: Bool = false) {
        stop()
        guard !lines.isEmpty, lines.indices.contains(card * 2) else { return }
        let installed = AVSpeechSynthesisVoice.speechVoices()
        for lang in Set(lines.map(\.language)) {
            guard let voice = lang.installed(in: installed) else {
                note = lang.title + " · " + L("本机缺少普通系统语音，请更换朗读语言。")
                return
            }
            voices[lang] = voice
        }
        plan = lines
        position = export ? 0 : card * 2
        let speaker = AVSpeechSynthesizer()
        engine = speaker
        if export {
            wave = WeakWave()
            mode = .rendering
        } else {
            speaker.delegate = self
            mode = .playing
        }
        nextPart()
    }

    func togglePause() {
        guard let engine else { return }
        if mode == .playing {
            if waitingForNext {
                delay?.cancel(); delay = nil
                mode = .paused
            } else if engine.pauseSpeaking(at: .immediate) { mode = .paused }
        } else if mode == .paused {
            mode = .playing
            if waitingForNext { scheduleNext() }
            else if !engine.continueSpeaking() { start(plan, at: position / 2) }
        }
    }

    private func scheduleNext() {
        let token = generation, index = position
        let gap = plan[index].pause
        waitingForNext = true
        guard mode == .playing else { return }
        delay = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(gap)) } catch { return }
            guard let self, !Task.isCancelled, self.generation == token,
                  self.mode == .playing, self.position == index else { return }
            self.waitingForNext = false
            self.position += 1
            self.nextPart()
        }
    }

    private func nextPart() {
        guard let speaker = engine else { return }
        guard plan.indices.contains(position) else {
            if let wave {
                do {
                    let bytes = try wave.finish(expected: plan.count)
                    stop()
                    file = WeakAudioFile(data: bytes)
                } catch { fail() }
            } else {
                stop()
                note = L("本组弱句已听完")
            }
            return
        }
        let line = plan[position]
        let speech = AVSpeechUtterance(string: line.text)
        guard let voice = voices[line.language] else { fail(); return }
        speech.voice = voice
        speech.rate = AVSpeechUtteranceDefaultSpeechRate * 0.88
        guard let wave else {
            speaker.speak(speech)
            return
        }
        let token = generation, index = position
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            guard let self, self.generation == token, self.position == index else { return }
            self.fail()
        }
        speaker.write(speech) { [weak self] buffer in
            do {
                guard try wave.consume(buffer, index: index, gap: line.pause) else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token, self.position == index else { return }
                    self.watchdog?.cancel()
                    self.position += 1
                    self.nextPart()
                }
            } catch {
                let oversized = (error as? WeakWave.Failure) == .tooLong
                wave.discard()
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token else { return }
                    self.fail(oversized: oversized)
                }
            }
        }
    }

    private func fail(oversized: Bool = false) {
        stop()
        note = oversized ? L("音频超过 15 分钟，未导出。仍可顺序听练。") : L("本机未能合成语音，请更换朗读语言或直接听练。")
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self, weak synthesizer] in
            guard let self, let synthesizer, self.engine === synthesizer,
                  !self.waitingForNext, self.plan.indices.contains(self.position) else { return }
            self.scheduleNext()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self, weak synthesizer] in
            guard let self, let synthesizer, self.engine === synthesizer else { return }
            self.stop(reset: false)
        }
    }
}
