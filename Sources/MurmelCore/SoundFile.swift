import AVFoundation

/// Compressed sound files.
public enum SoundFile {
    /// Writes one channel per track. The tracks are bare 16 bit samples; a shorter one ends in silence.
    static func write(_ tracks: [Data], to url: URL, bitRate: Int = 48_000) throws {
        let file = try AVAudioFile(
            forWriting: url,
            settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: SpeechEngine.sampleRate, AVNumberOfChannelsKey: tracks.count,
                AVEncoderBitRateKey: bitRate,
            ])
        let count = (tracks.map(\.count).max() ?? 0) / 2, size = 1 << 16
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(size)) else { return }
        for start in stride(from: 0, to: count, by: size) {
            let length = min(size, count - start)
            buffer.frameLength = AVAudioFrameCount(length)
            for (channel, data) in tracks.enumerated() {
                let samples = WaveFile.samples(pcm: data.dropFirst(2 * start).prefix(2 * length))
                let target = buffer.floatChannelData![channel]
                for index in 0..<length { target[index] = index < samples.count ? samples[index] : 0 }
            }
            try file.write(from: buffer)
        }
        file.close()
    }

    /// The whole file as 16 kHz mono.
    static func samples(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url), resampler = Resampler(sampleRate: file.processingFormat.sampleRate)
        var samples: [Float] = []
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1 << 16) else { return [] }
        while file.framePosition < file.length {
            try file.read(into: buffer)
            if buffer.frameLength == 0 { break }
            samples += resampler.convert(buffer.withUnsafeAudioBufferList { Resampler.mixdown($0) })
        }
        return samples
    }
}

extension Meeting {
    public enum ImportFailure: Error, LocalizedError {
        case noSound(String)
        public var errorDescription: String? {
            switch self { case .noSound(let name): "“\(name)” has no sound that Murmel can read." }
        }
    }

    /// Makes a meeting from a sound or video file. All voices are on one track, so they are told apart like the other side of a call.
    public static func importSound(_ file: URL, in library: URL = Meeting.library) async throws -> Meeting {
        let name = file.lastPathComponent, asset = AVURLAsset(url: file)
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty else { throw ImportFailure.noSound(name) }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(
            audioTracks: tracks,
            audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: SpeechEngine.sampleRate, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
            ])
        guard reader.canAdd(output) else { throw ImportFailure.noSound(name) }
        let sound = reader.outputProvider(for: output)
        try reader.start()

        let created = (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now
        var info = MeetingInfo(title: file.deletingPathExtension().lastPathComponent, start: created)
        info.source = name
        // Stays there if Murmel quits in the middle. Half a recording must not look like a whole one.
        info.failure = "The import was interrupted."
        // Stays there even after the part was written down.
        info.warning = "Only a part of the recording is here. To get all of it, move this meeting to the Trash and import “\(name)” again."
        let meeting = try create(info, in: library)
        do {
            try Data().write(to: meeting.recording(.others))
            let handle = try FileHandle(forWritingTo: meeting.recording(.others))
            var bytes = 0
            while let buffer = try await sound.next() {
                try Task.checkCancellation()
                guard case .dataBuffer(let data) = buffer.content else { continue }
                try handle.write(contentsOf: data)
                bytes += data.count
            }
            try handle.close()
            guard bytes > 0 else { throw ImportFailure.noSound(name) }
            info.failure = nil
            info.warning = nil
            info.end = created.addingTimeInterval(Double(bytes / 2) / Double(SpeechEngine.sampleRate))
            try meeting.save(info)
            return meeting
        } catch {
            // Only what this function made a moment ago.
            try? FileManager.default.removeItem(at: meeting.folder)
            throw error
        }
    }
}
