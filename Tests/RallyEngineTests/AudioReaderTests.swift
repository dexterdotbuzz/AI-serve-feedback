import AVFoundation
import Testing
@testable import RallyEngine

/// Recordings can have holes in the sound, for example when a call comes in. Later hits must keep their place on the clock.
@Suite(.serialized) struct AudioReaderTests {
    /// Writes hiss with a click at each of `clicks`.
    private func recording(seconds: Double, clicks: [Double]) async throws -> URL {
        let rate = 48_000.0, packet = 1_024
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96_000])
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for first in stride(from: 0, to: Int(seconds * rate), by: packet) {
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(packet)))
            buffer.frameLength = AVAudioFrameCount(packet)
            for i in 0..<packet {
                let time = Double(first + i) / rate
                var value = Float.random(in: -0.002...0.002)
                for click in clicks where time >= click && time < click + 0.03 { value += Float.random(in: -1...1) * 0.4 * Float(exp(-(time - click) / 0.006)) }
                buffer.floatChannelData![0][i] = value
            }
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            #expect(input.append(try sample(from: buffer, at: CMTime(value: CMTimeValue(first), timescale: CMTimeScale(rate)))))
        }
        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed)
        return url
    }

    private func sample(from buffer: AVAudioPCMBuffer, at time: CMTime) throws -> CMSampleBuffer {
        var sample: CMSampleBuffer?
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: time, decodeTimeStamp: .invalid)
        CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: buffer.format.formatDescription, sampleCount: CMItemCount(buffer.frameLength), sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample)
        let made = try #require(sample)
        CMSampleBufferSetDataBufferFromAudioBufferList(made, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: buffer.audioBufferList)
        return made
    }

    private func loudTimes(_ url: URL, seconds: Double) async throws -> [Double] {
        try await MatchAnalyzer().listen(to: AVURLAsset(url: url), duration: seconds) { _ in }.filter { $0.strength >= 15 }.map(\.time)
    }

    @Test func hitsAreWhereTheyWereRecorded() async throws {
        let clicks = [3.0, 14.95, 15.4, 29.0, 38.5]
        let url = try await recording(seconds: 40, clicks: clicks)
        defer { try? FileManager.default.removeItem(at: url) }
        let found = try await loudTimes(url, seconds: 40)
        #expect(found.count == clicks.count)
        for (a, b) in zip(found, clicks) { #expect(abs(a - b) < 0.04, "\(a) should be \(b)") }
    }

    /// The fixture is hiss with four clicks and 2.5 s missing after second 10. AVFoundation plays it as if nothing were missing.
    @Test func aHoleInTheSoundDoesNotShiftLaterHits() async throws {
        let url = try #require(Bundle.module.url(forResource: "sound-with-hole", withExtension: "mov", subdirectory: "Fixtures"))
        let found = try await loudTimes(url, seconds: 30)
        for expected in [5.0, 13.5, 18, 26] { #expect(found.contains { abs($0 - expected) < 0.1 }, "nothing near \(expected) in \(found)") }
    }
}
