import AVFoundation
import XCTest
@testable import SnapCards

final class WeakListeningTests: XCTestCase {
    func testPreviewMatchesOnlyLiveWeakCardsAndDoesNotMutateBook() throws {
        var book = Demo.sample(forHome: true)
        let deck = book.decks[0], other = book.decks[1]
        for i in [3, 1, 0] { try book.recordSpeaking(deck.cards[i], in: deck.id, needsRetry: true) }
        try book.recordSpeaking(other.cards[0], in: other.id, needsRetry: true)
        book.decks[0].cards[1].deletedAt = Demo.now
        let before = book.decks[0].cards.map(\.schedule)
        let lines = WeakLine.plan(book.decks[0], front: .japanese, back: .english)
        XCTAssertEqual(lines.map(\.text), [deck.cards[0].front, deck.cards[0].back, deck.cards[3].front, deck.cards[3].back])
        XCTAssertEqual(lines.map(\.language), [.japanese, .english, .japanese, .english])
        XCTAssertEqual(lines.map(\.pause), [2, 1, 2, 0])
        XCTAssertEqual(before, book.decks[0].cards.map(\.schedule))
        XCTAssertTrue(WeakLine.plan(deck, front: .automatic, back: .automatic).isEmpty)
        book.decks[0].deletedAt = Demo.now
        XCTAssertTrue(WeakLine.plan(book.decks[0], front: .automatic, back: .automatic).isEmpty)
    }

    private func samples(_ n: Int, rate: Double, integer: Bool = false, silent: Bool = false) throws -> AVAudioPCMBuffer {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: integer ? .pcmFormatInt16 : .pcmFormatFloat32,
                                                sampleRate: rate, channels: 1, interleaved: false))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(1, n))))
        buffer.frameLength = AVAudioFrameCount(n)
        for i in 0..<n {
            if integer { buffer.int16ChannelData?[0][i] = silent ? 0 : -8192 }
            else { buffer.floatChannelData?[0][i] = silent ? 0 : 0.5 }
        }
        return buffer
    }

    func testMixedRatesProduceDecodableWAVWithExactPause() throws {
        let sink = WeakWave()
        XCTAssertFalse(try sink.consume(samples(1600, rate: 16000, integer: true), index: 0, gap: 2))
        XCTAssertTrue(try sink.consume(samples(0, rate: 16000), index: 0, gap: 2))
        XCTAssertFalse(try sink.consume(samples(0, rate: 16000), index: 0, gap: 2))
        XCTAssertFalse(try sink.consume(samples(4800, rate: 48000), index: 1, gap: 0))
        XCTAssertThrowsError(try sink.finish(expected: 2))
        XCTAssertTrue(try sink.consume(samples(1, rate: 48000), index: 1, gap: 0))
        let data = try sink.finish(expected: 2)
        let player = try AVAudioPlayer(data: data)
        XCTAssertEqual(player.duration, 2.2, accuracy: 0.002)
        XCTAssertEqual(player.numberOfChannels, 1)
        XCTAssertEqual(data.count, 44 + 52800 * 2)
        XCTAssertTrue(data[4844..<100844].allSatisfy { $0 == 0 })
        XCTAssertThrowsError(try sink.finish(expected: 2))
    }

    func testCancelledSilentAndOversizeBuffersNeverYieldFiles() throws {
        let sink = WeakWave()
        _ = try sink.consume(samples(200, rate: 24000), index: 0, gap: 2)
        sink.discard()
        XCTAssertFalse(try sink.consume(samples(0, rate: 24000), index: 0, gap: 2))
        XCTAssertThrowsError(try sink.finish(expected: 1))
        let quiet = WeakWave()
        _ = try quiet.consume(samples(100, rate: 24000, silent: true), index: 0, gap: 0)
        XCTAssertThrowsError(try quiet.consume(samples(0, rate: 24000), index: 0, gap: 0))
        let capped = WeakWave(maxFrames: 100)
        _ = try capped.consume(samples(100, rate: 24000), index: 0, gap: 2)
        XCTAssertThrowsError(try capped.consume(samples(0, rate: 24000), index: 0, gap: 2)) { error in
            XCTAssertEqual(error as? WeakWave.Failure, .tooLong)
        }
        XCTAssertThrowsError(try capped.finish(expected: 1))
    }

    @MainActor
    func testInstalledVoiceWritesPlayableFileAndCanCancel() async throws {
        try XCTSkipIf(WeakLanguage.english.installed(in: AVSpeechSynthesisVoice.speechVoices()) == nil,
                      "Needs an installed standard English voice")
        let card = Card(front: "What time is it?", back: "It is three o'clock.")
        var deck = Deck(name: "Time", emoji: "🕒", color: 0, cards: [card])
        deck.speakingRetryIDs = [card.id]
        let lines = WeakLine.plan(deck, front: .english, back: .english)
        let audio = WeakListening()
        defer { audio.stop() }
        audio.start(lines, export: true)
        audio.stop()
        XCTAssertNil(audio.file)
        audio.start(lines, export: true)
        for _ in 0..<300 {
            if audio.mode != .rendering { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let bytes = try XCTUnwrap(audio.file?.data, audio.note ?? "Did not finish writing speech")
        let player = try AVAudioPlayer(data: bytes)
        XCTAssertGreaterThan(player.duration, 2)
        XCTAssertEqual(player.numberOfChannels, 1)
    }
}
