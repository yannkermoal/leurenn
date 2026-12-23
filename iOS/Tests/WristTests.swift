import AVFoundation
import Foundation
import Testing
@testable import TouchPresent

@MainActor
struct WristTests {
    /// Une transcription d'essai : retient le son reçu, dit ce qu'on lui souffle.
    private final class FakeEar: Ear, @unchecked Sendable {
        var frames = 0, isStopped = false
        func hear(_ buffer: AVAudioPCMBuffer) { frames += Int(buffer.frameLength) }
        func stop() { isStopped = true }
    }

    private func tone(_ seconds: Double, rate: Double = 48000, at start: Double = 0) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!, count = Int(seconds * rate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = AVAudioFrameCount(count)
        for place in 0..<count { buffer.floatChannelData![0][place] = Float(sin(2 * .pi * 440 * (start + Double(place) / rate))) * 0.4 }
        return buffer
    }

    @Test func messagesCrossTheLinkUnchanged() throws {
        let id = UUID(), call = WristCall.sound(session: id, number: 7, packets: Data([1, 2, 3]))
        #expect(WristCall(call.data) == call && WristCall(WristCall.start(session: id, cookie: nil).data) == .start(session: id, cookie: nil))
        var news = WristNews()
        news.answers = (0..<6).map { _ in .init(id: UUID(), question: String(repeating: "é", count: 300), answer: String(repeating: "é", count: 600), note: "Tarifs", state: .done) }
        #expect(WristNews(news.data) == news && news.data.count < 60_000)
        #expect(WristCall(Data("autre chose".utf8)) == nil && WristNews(Data()) == nil)
    }

    /// Dix secondes de son : elles arrivent entières, au bon ton, et passent en Bluetooth.
    @Test func soundCrossesTheLinkIntact() throws {
        let packer = try #require(WristSound.Packer())
        let unpacker = try #require(WristSound.Unpacker(cookie: packer.cookie))
        var size = 0, heard: [Float] = []
        for step in 0..<100 {
            let packets = packer.pack(tone(0.1, at: Double(step) * 0.1))
            size += packets.count
            guard !packets.isEmpty, let buffer = unpacker.unpack(packets) else { continue }
            heard.append(contentsOf: UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        }
        #expect(abs(Double(heard.count) / 16000 - 10) < 0.3)
        #expect(size < 60_000, "\(size) octets pour dix secondes")
        let middle = heard[32000..<48000], crossings = zip(middle, middle.dropFirst()).count { $0 < 0 && $1 >= 0 }
        #expect(abs(crossings - 440) <= 2)
        #expect((middle.max() ?? 0) > 0.3)
        #expect(unpacker.unpack(Data([255, 255, 1])) == nil)
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<60 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
    }

    @Test func theWatchMicrophoneFeedsTheListening() async throws {
        let fake = FakeEar(), listening = Listening(client: { nil })
        listening.automatic = false
        var say: ((EarText) -> Void)?
        let ear = WristEar { _, onText in
            try await Task.sleep(for: .milliseconds(200))
            say = onText
            return fake
        }
        let desk = WristDesk(listening: listening, ear: ear), packer = try #require(WristSound.Packer()), id = UUID()
        #expect(desk.answer(.start(session: id, cookie: packer.cookie)).ear == .starting)
        // Le son arrivé pendant l'ouverture n'est pas perdu.
        let first = packer.pack(tone(1))
        _ = desk.answer(.sound(session: id, number: 1, packets: first))
        try await wait { listening.state == .on }
        #expect(desk.answer(.news).ear == .watch && fake.frames > 14000)
        // Un morceau reçu deux fois n'est entendu qu'une ; celui d'une autre écoute est ignoré.
        let before = fake.frames
        _ = desk.answer(.sound(session: id, number: 1, packets: first))
        _ = desk.answer(.sound(session: UUID(), number: 9, packets: first))
        #expect(fake.frames == before)
        _ = desk.answer(.sound(session: id, number: 2, packets: packer.pack(tone(1))))
        #expect(fake.frames > before)
        say?(EarText(text: "Et vous livrez en combien de temps ?", isFinal: true))
        let news = desk.answer(.news)
        #expect(news.answers.map(\.state) == [.heard] && news.answers.first?.question.contains("combien de temps") == true)
        #expect(desk.answer(.stop).ear == .off && fake.isStopped)
        // L'iPhone reprend ensuite son propre micro.
        listening.start()
        #expect(listening.place != .watch)
        listening.stop()
    }

    @Test func theWatchFollowsWhenThePhoneAlreadyListens() async throws {
        let listening = Listening(client: { nil }), ear = WristEar { _, _ in FakeEar() }
        listening.choose(.phone)
        listening.start()
        try await wait { listening.state == .on }
        let desk = WristDesk(listening: listening, ear: ear)
        #expect(desk.answer(.start(session: UUID(), cookie: nil)).ear == .elsewhere)
        // Arrêter au poignet n'arrête pas l'iPhone.
        #expect(desk.answer(.stop).ear == .elsewhere && listening.isOn)
        listening.stop()
    }
}
