import AVFAudio
import Foundation

/// Audio in, notes out, on the phone: `server/app/transcribe/`, ported so a capture needs no
/// network. `make ios-eval` scores it against eval/fragments the same way `make eval` scores
/// the Python, and the two should agree (docs/decisions.md).
enum Transcriber {
    static let grid = 0.25 // beats: onsets are judged against the nearest sixteenth
    static let lean = 0.25 // semitones off center: past this, the neighbor is a real candidate
    static let maxAlternatives = 2
    /// Semitones: a note outside the key, sung at least this far toward a neighbor in the key, is
    /// taken to be that neighbor. Chosen on the odd-numbered eval fragments only.
    static let keyLean = 0.1

    struct Transcription: Equatable {
        let tempoBpm: Double?
        let beatOnsets: [Double]
        let notes: [Note]
        let key: String?
    }

    /// Find the snaps, fit a tempo through them, track the pitch, cut it into notes.
    ///
    /// Beats count from the first snap. With no steady snaps there is no tempo: beats are then
    /// seconds from the start of the recording, and every note's timing confidence is 0.
    static func transcribe(_ file: URL) -> Transcription {
        transcribe(samples: AudioLoader.load(file))
    }

    static func transcribe(samples: [Float]) -> Transcription {
        guard !samples.isEmpty else { return Transcription(tempoBpm: nil, beatOnsets: [], notes: [], key: nil) }
        let track = PitchTrack(samples: samples)
        let start = track.humStart ?? 0
        let heard = Snaps.find(in: samples, before: start)
        let fitted = Snaps.fitGrid(heard)
        var raw = track.notes(after: start)
        // The key is read from the notes as heard, then the notes are read again in that key. The
        // key reported is the one they were read in.
        let key = KeyDetection.detect(raw.map { score($0, grid: fitted) })
        if let key {
            let inKey = KeyDetection.scale(key)
            raw = raw.map { towardKey($0, inKey: inKey) }
        }
        return Transcription(
            tempoBpm: fitted.map { (($0.bpm) * 10).rounded(.toNearestOrEven) / 10 },
            beatOnsets: fitted == nil ? [] : heard,
            notes: raw.map { score($0, grid: fitted) },
            key: key
        )
    }

    /// A hummed note that rounds to a semitone outside the key, but was sung leaning toward its
    /// neighbor in the key, is most often that neighbor sung flat or sharp. The semitone heard
    /// becomes the first alternative.
    static func towardKey(_ note: PitchTrack.RawNote, inKey: Set<Int>) -> PitchTrack.RawNote {
        guard !inKey.contains(((note.midi % 12) + 12) % 12) else { return note }
        let neighbor = note.midi + (note.pitch > Double(note.midi) ? 1 : -1)
        guard inKey.contains(((neighbor % 12) + 12) % 12), abs(note.pitch - Double(note.midi)) >= keyLean else {
            return note
        }
        let others = note.runnersUp.filter { $0 != note.midi && $0 != neighbor }
        return PitchTrack.RawNote(start: note.start, end: note.end, midi: neighbor, pitch: note.pitch,
                                  voicing: note.voicing, wobble: note.wobble, runnersUp: [note.midi] + others)
    }

    static func score(_ note: PitchTrack.RawNote, grid fitted: Snaps.Grid?) -> Note {
        Note(
            midi: note.midi,
            onsetBeat: round3(fitted?.beat(note.start) ?? note.start),
            durationBeats: round3(fitted.map { (note.end - note.start) / $0.period } ?? note.end - note.start),
            pitchConfidence: round3(pitchConfidence(note)),
            timingConfidence: round3(timingConfidence(note, grid: fitted)),
            alternatives: alternatives(note)
        )
    }

    /// How sure the voicing was, times how close to the middle of the semitone it sat, times
    /// how steady it held. Vibrato (a quarter semitone either way) costs nothing.
    static func pitchConfidence(_ note: PitchTrack.RawNote) -> Double {
        let centered = 1 - 2 * abs(note.pitch - Double(note.midi))
        let steady = 1 - min(1, max(0, note.wobble - 0.25) / 0.75)
        return clip(note.voicing * centered * steady)
    }

    /// 1 on a sixteenth, 0 halfway between two; less if the snaps themselves were uneven.
    static func timingConfidence(_ note: PitchTrack.RawNote, grid fitted: Snaps.Grid?) -> Double {
        guard let fitted else { return 0 }
        let beat = fitted.beat(note.start)
        let off = abs(beat - Double(pythonRound(beat / grid)) * grid) / (grid / 2)
        return clip((1 - off) * (1 - fitted.jitter / Snaps.maxJitter))
    }

    /// What else the note might have been, best first: the other semitones the voice spent
    /// time on, then the neighbor it leaned toward if it sat well off center.
    static func alternatives(_ note: PitchTrack.RawNote) -> [Int] {
        var found = note.runnersUp
        let leaning = note.pitch - Double(note.midi)
        let neighbor = note.midi + (leaning > 0 ? 1 : -1)
        if abs(leaning) >= lean, !found.contains(neighbor) { found.append(neighbor) }
        return Array(found.prefix(maxAlternatives))
    }

    private static func clip(_ value: Double) -> Double { min(1, max(0, value)) }
}

/// Decode a recording (AAC in .m4a, WAV) to mono samples at 22,050 Hz, as the server's
/// `audio.py` does with ffmpeg: two channels mix as (left + right) / √2.
enum AudioLoader {
    static func load(_ file: URL) -> [Float] {
        guard let audio = try? AVAudioFile(forReading: file),
              audio.length > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat,
                                            frameCapacity: AVAudioFrameCount(audio.length)),
              (try? audio.read(into: buffer)) != nil,
              let channels = buffer.floatChannelData else { return [] }
        let count = Int(buffer.frameLength), channelCount = Int(audio.processingFormat.channelCount)
        let scale: Float = channelCount == 2 ? 1 / Float(2).squareRoot() : 1 / Float(channelCount)
        var mono = [Float](repeating: 0, count: count)
        for channel in 0..<channelCount {
            for index in 0..<count { mono[index] += channels[channel][index] * (channelCount == 1 ? 1 : scale) }
        }
        return resample(mono, from: audio.processingFormat.sampleRate)
    }

    static func resample(_ samples: [Float], from rate: Double) -> [Float] {
        if rate == DSP.sampleRate { return samples }
        guard let input = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let output = AVAudioFormat(standardFormatWithSampleRate: DSP.sampleRate, channels: 1),
              let converter = AVAudioConverter(from: input, to: output),
              let source = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: AVAudioFrameCount(samples.count)),
              let target = AVAudioPCMBuffer(
                pcmFormat: output,
                frameCapacity: AVAudioFrameCount(Double(samples.count) * DSP.sampleRate / rate) + 1024),
              let sourceData = source.floatChannelData else { return [] }
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        samples.withUnsafeBufferPointer { buffer in
            if let base = buffer.baseAddress { sourceData[0].update(from: base, count: samples.count) }
        }
        source.frameLength = AVAudioFrameCount(samples.count)
        var given = false
        _ = converter.convert(to: target, error: nil) { _, status in
            if given {
                status.pointee = .endOfStream
                return nil
            }
            given = true
            status.pointee = .haveData
            return source
        }
        guard let targetData = target.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: targetData[0], count: Int(target.frameLength)))
    }
}
