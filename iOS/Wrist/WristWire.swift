import AVFoundation
import Foundation

// Ce que la montre et l'iPhone se disent. Fichier commun aux deux apps.

/// Un message de la montre. L'iPhone répond toujours par des nouvelles (`WristNews`).
enum WristCall: Codable, Equatable {
    /// Le micro de la montre s'ouvre. `cookie` : de quoi décoder son son.
    case start(session: UUID, cookie: Data?)
    /// Un morceau de son, compressé. Numérotés : un morceau arrivé deux fois ou en retard est ignoré.
    case sound(session: UUID, number: Int, packets: Data)
    case stop
    /// « Répondre à ce qui vient d'être dit. »
    case answerNow
    /// Une question dictée au poignet.
    case ask(String)
    /// Rien à dire : juste des nouvelles.
    case news

    var data: Data { (try? PropertyListEncoder.wire.encode(self)) ?? Data() }
    init?(_ data: Data) {
        guard let value = try? PropertyListDecoder().decode(Self.self, from: data) else { return nil }
        self = value
    }
}

/// Où en est l'écoute, vu du poignet.
struct WristNews: Codable, Equatable {
    struct Answer: Codable, Equatable, Identifiable {
        enum State: String, Codable { case heard, working, done, failed }
        var id: UUID
        var question: String
        var answer: String
        /// D'où vient la réponse, ou ce qui l'a empêchée.
        var note: String?
        var state: State
    }

    enum Ear: String, Codable {
        case off, starting
        /// Le micro de la montre.
        case watch
        /// L'iPhone ou le Mac écoute déjà : la montre montre ses réponses, sans ouvrir son micro.
        case elsewhere
    }

    var ear = Ear.off
    var words = ""
    /// Les plus récentes, la dernière à la fin.
    var answers: [Answer] = []
    var problem: String?

    var isWorking: Bool { answers.contains { $0.state == .working } }

    var data: Data { (try? PropertyListEncoder.wire.encode(self)) ?? Data() }
    init() {}
    init?(_ data: Data) {
        guard let value = try? PropertyListDecoder().decode(Self.self, from: data) else { return nil }
        self = value
    }
}

private extension PropertyListEncoder {
    static var wire: PropertyListEncoder {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return encoder
    }
}

/// La voix, compressée pour passer en Bluetooth : AAC, 16 kHz, une voie, environ 4 ko par seconde.
enum WristSound {
    static let voice = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    static let rate = 32000

    static var packed: AVAudioFormat? {
        var description = AudioStreamBasicDescription(mSampleRate: 16000, mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 0, mBytesPerPacket: 0,
                                                      mFramesPerPacket: 1024, mBytesPerFrame: 0, mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0)
        return AVAudioFormat(streamDescription: &description)
    }

    /// Compresse au fil de l'eau. Une seule file à la fois, celle du son.
    final class Packer: @unchecked Sendable {
        private let encoder: AVAudioConverter
        private let format: AVAudioFormat
        private var resampler: AVAudioConverter?
        private var waiting: [AVAudioPCMBuffer] = []

        init?() {
            guard let format = WristSound.packed, let encoder = AVAudioConverter(from: WristSound.voice, to: format) else { return nil }
            encoder.bitRate = WristSound.rate
            self.format = format
            self.encoder = encoder
        }

        var cookie: Data? { encoder.magicCookie }

        /// Les paquets prêts, chacun précédé de sa taille. Vide tant qu'il n'y a pas de quoi en remplir un.
        func pack(_ buffer: AVAudioPCMBuffer) -> Data {
            guard let voice = voice(buffer) else { return Data() }
            waiting.append(voice)
            var out = Data()
            while true {
                let packets = AVAudioCompressedBuffer(format: format, packetCapacity: 8, maximumPacketSize: max(encoder.maximumOutputPacketSize, 768))
                let status = encoder.convert(to: packets, error: nil) { [self] _, status in
                    status.pointee = waiting.isEmpty ? .noDataNow : .haveData
                    return waiting.isEmpty ? nil : waiting.removeFirst()
                }
                guard packets.packetCount > 0, let sizes = packets.packetDescriptions else { break }
                for index in 0..<Int(packets.packetCount) {
                    let packet = sizes[index]
                    withUnsafeBytes(of: UInt16(packet.mDataByteSize).littleEndian) { out.append(contentsOf: $0) }
                    out.append(Data(bytes: packets.data + Int(packet.mStartOffset), count: Int(packet.mDataByteSize)))
                }
                if status != .haveData { break }
            }
            return out
        }

        private func voice(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
            guard buffer.frameLength > 0 else { return nil }
            if resampler?.inputFormat != buffer.format {
                resampler = AVAudioConverter(from: buffer.format, to: WristSound.voice)
                resampler?.downmix = true
                resampler?.primeMethod = .none
            }
            let room = AVAudioFrameCount(Double(buffer.frameLength) * WristSound.voice.sampleRate / buffer.format.sampleRate) + 64
            guard let resampler, let out = AVAudioPCMBuffer(pcmFormat: WristSound.voice, frameCapacity: room) else { return nil }
            var given = false
            resampler.convert(to: out, error: nil) { _, status in
                status.pointee = given ? .noDataNow : .haveData
                defer { given = true }
                return given ? nil : buffer
            }
            return out.frameLength > 0 ? out : nil
        }
    }

    /// Le chemin inverse, sur l'iPhone.
    final class Unpacker {
        private let decoder: AVAudioConverter
        private let format: AVAudioFormat

        init?(cookie: Data?) {
            guard let format = WristSound.packed, let decoder = AVAudioConverter(from: format, to: WristSound.voice) else { return nil }
            if let cookie { decoder.magicCookie = cookie }
            self.format = format
            self.decoder = decoder
        }

        func unpack(_ data: Data) -> AVAudioPCMBuffer? {
            var packets: [Data] = [], rest = data[...]
            while rest.count > 2 {
                let size = Int(rest[rest.startIndex]) | Int(rest[rest.startIndex + 1]) << 8
                rest = rest.dropFirst(2)
                guard size > 0, size <= rest.count else { break }
                packets.append(Data(rest.prefix(size)))
                rest = rest.dropFirst(size)
            }
            guard !packets.isEmpty, let out = AVAudioPCMBuffer(pcmFormat: WristSound.voice, frameCapacity: AVAudioFrameCount(packets.count + 2) * 1024) else { return nil }
            let format = format
            decoder.convert(to: out, error: nil) { _, status in
                guard !packets.isEmpty else {
                    status.pointee = .noDataNow
                    return nil
                }
                let packet = packets.removeFirst()
                let buffer = AVAudioCompressedBuffer(format: format, packetCapacity: 1, maximumPacketSize: packet.count)
                packet.copyBytes(to: buffer.data.assumingMemoryBound(to: UInt8.self), count: packet.count)
                buffer.packetCount = 1
                buffer.byteLength = UInt32(packet.count)
                buffer.packetDescriptions?.pointee = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(packet.count))
                status.pointee = .haveData
                return buffer
            }
            return out.frameLength > 0 ? out : nil
        }
    }
}
