import AVFoundation

/// RORRE 음원 만들기. 원본 음원을 타임라인대로 다시 뽑아 파일로 저장한다.
///
/// 결과 파일의 시간 = 게임 시각이라, 플레이어는 이 파일을 보통 곡처럼 틀면 된다.
/// (느려짐·빨라짐·되감기·건너뛰기가 이미 소리에 들어 있어서 노트와 판정 계산은 그대로다.)
/// 한 번 만든 파일은 캐시 폴더에 두고 다시 쓴다.
enum RorreAudio {
    enum Failure: Error { case unreadable }

    private static let chunkFrames = 16_384

    /// `folder`를 주지 않으면 앱 캐시 폴더에 둔다.
    static func renderedFile(source: URL, timeline: AudioTimeline, length: Double, name: String,
                             folder customFolder: URL? = nil) throws -> URL {
        let fm = FileManager.default
        let folder = try customFolder ?? fm.url(for: .cachesDirectory, in: .userDomainMask,
                                                appropriateFor: nil, create: true)
            .appendingPathComponent("rorre", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)

        let size = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let key = timeline.fingerprint(length: length, sourceSize: size)
        let target = folder.appendingPathComponent("\(name)-\(key).caf")
        if let existing = try? AVAudioFile(forReading: target), existing.length > 0 { return target }

        // 같은 채보의 옛 파일은 지운다.
        for url in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where url.lastPathComponent.hasPrefix("\(name)-") {
            try? fm.removeItem(at: url)
        }

        let temp = folder.appendingPathComponent("\(name)-rendering.caf")
        try? fm.removeItem(at: temp)
        try render(source: source, timeline: timeline, length: length, to: temp)
        try fm.moveItem(at: temp, to: target)
        return target
    }

    private static func render(source: URL, timeline: AudioTimeline, length: Double, to destination: URL) throws {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        let channels = Int(format.channelCount)
        guard input.length > 0,
              let whole = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(input.length)) else {
            throw Failure.unreadable
        }
        try input.read(into: whole)
        guard let samples = whole.floatChannelData else { throw Failure.unreadable }
        let sourceFrames = Int(whole.frameLength)
        let rate = format.sampleRate

        let output = try AVAudioFile(forWriting: destination, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let chunk = AVAudioPCMBuffer(pcmFormat: output.processingFormat,
                                           frameCapacity: AVAudioFrameCount(chunkFrames)),
              let out = chunk.floatChannelData else { throw Failure.unreadable }

        var cursor = timeline.makeCursor(step: 1 / rate)
        // 건너뛰거나 되돌아간 직후 2ms는 소리를 서서히 키워 '딱' 소리가 귀를 때리지 않게 한다.
        let fade = max(1, Int(0.002 * rate))
        var sinceJump = fade
        let total = Int((length + 1) * rate)
        var done = 0
        while done < total {
            let count = min(chunkFrames, total - done)
            chunk.frameLength = AVAudioFrameCount(count)
            for i in 0..<count {
                _ = cursor.applyDue()
                if cursor.takeJump() { sinceJump = 0 }
                var gain: Float = 1
                if sinceJump < fade {
                    gain = Float(sinceJump) / Float(fade)
                    sinceJump += 1
                }
                let p = cursor.position * rate
                if p >= 0, p < Double(sourceFrames - 1) {
                    let i0 = Int(p)
                    let f = Float(p - Double(i0))
                    for c in 0..<channels {
                        let s = samples[c]
                        out[c][i] = (s[i0] + (s[i0 + 1] - s[i0]) * f) * gain
                    }
                } else {
                    for c in 0..<channels { out[c][i] = 0 }
                }
                cursor.advance()
            }
            try output.write(from: chunk)
            done += count
        }
    }
}
