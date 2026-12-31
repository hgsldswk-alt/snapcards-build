import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct WeakAudioFile: FileDocument {
    static var readableContentTypes: [UTType] { [.wav] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

final class WeakWave: @unchecked Sendable {
    enum Failure: Error, Equatable { case unsupported, tooLong, silent }
    static let rate = 24_000
    private let lock = NSLock()
    private let maxFrames: Int
    private var pcm = Data(repeating: 0, count: 44)
    private var part = 0
    private var audible = false
    private var closed = false

    init(maxFrames: Int = WeakWave.rate * 60 * 15) { self.maxFrames = maxFrames }

    func discard() {
        lock.lock(); defer { lock.unlock() }
        closed = true
        pcm = Data()
    }

    func consume(_ buffer: AVAudioBuffer, index: Int, gap: Double) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !closed, index == part else { return false }
        guard let input = buffer as? AVAudioPCMBuffer else { throw Failure.unsupported }
        if input.frameLength <= 1 {
            guard audible else { throw Failure.silent }
            let silence = Int(gap * Double(Self.rate))
            try reserve(silence)
            pcm.append(Data(repeating: 0, count: silence * 2))
            part += 1
            audible = false
            return true
        }
        let sourceRate = input.format.sampleRate
        guard (8_000...192_000).contains(sourceRate), input.format.channelCount > 0 else { throw Failure.unsupported }
        let frames = Int(input.frameLength), stride = input.stride
        let floats = input.floatChannelData?[0], integers = input.int16ChannelData?[0]
        guard floats != nil || integers != nil else { throw Failure.unsupported }
        func sample(_ i: Int) -> Float {
            if let floats { return floats[i * stride] }
            return Float(integers?[i * stride] ?? 0) / 32768
        }
        let step = sourceRate / Double(Self.rate)
        let count = Int((Double(frames) / step).rounded())
        try reserve(count)
        var block = [Int16](repeating: 0, count: count)
        for j in 0..<count {
            let x = Double(j) * step
            let i = min(Int(x), frames - 1)
            let a = sample(i), b = sample(min(i + 1, frames - 1))
            let value = a + (b - a) * Float(x - Double(i))
            guard value.isFinite else { throw Failure.unsupported }
            if abs(value) > 0.0001 { audible = true }
            block[j] = Int16(max(-1, min(1, value)) * 32767).littleEndian
        }
        block.withUnsafeBytes { pcm.append(contentsOf: $0) }
        return false
    }

    private func reserve(_ count: Int) throws {
        guard count >= 0, (pcm.count - 44) / 2 + count <= maxFrames else { throw Failure.tooLong }
    }

    func finish(expected: Int) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        guard !closed, !audible, part == expected, part > 0, pcm.count > 44 else { throw Failure.silent }
        var header = Data()
        func word<T: FixedWidthInteger>(_ value: T) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { header.append(contentsOf: $0) }
        }
        header.append(contentsOf: "RIFF".utf8); word(UInt32(pcm.count - 8))
        header.append(contentsOf: "WAVEfmt ".utf8); word(UInt32(16))
        word(UInt16(1)); word(UInt16(1)); word(UInt32(Self.rate)); word(UInt32(Self.rate * 2))
        word(UInt16(2)); word(UInt16(16)); header.append(contentsOf: "data".utf8)
        word(UInt32(pcm.count - 44))
        pcm.replaceSubrange(0..<44, with: header)
        closed = true
        return pcm
    }
}
