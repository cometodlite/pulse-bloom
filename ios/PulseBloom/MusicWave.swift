import Accelerate
import AVFoundation
import SpriteKit

/// 판정선 위에 그리는, 지금 들리는 음악의 파동.
/// 곡 파일에서 저음 위주의 파형을 미리 뽑아 두고, 재생 위치에 맞는 짧은 구간을 이어서 그린다.
final class MusicWave: SKShapeNode {
    /// 원본 소리에서 이만큼마다 한 점만 남긴다.
    private static let stride = 32
    private static let taps = 128
    /// 화면에 그리는 점의 수 (약 0.05초 구간)
    private static let points = 72
    /// 앞 프레임과 모양이 이어지는 자리를 찾는 범위 (약 ±0.012초)
    private static let search = 17

    private var samples: [Float] = []
    private var rate = 1.0
    private var shape = [Float](repeating: 0, count: MusicWave.points)
    private var width: CGFloat = 0
    private var height: CGFloat = 0

    convenience init(width: CGFloat, height: CGFloat, color: UIColor) {
        self.init()
        self.width = width
        self.height = height
        strokeColor = color
        fillColor = .clear
        lineWidth = 2.5
        lineCap = .round
        lineJoin = .round
        draw()
    }

    /// 곡을 다 읽기 전까지는 곧은 선으로 있는다.
    func load(_ url: URL) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let (samples, rate) = MusicWave.read(url) else { return }
            DispatchQueue.main.async {
                self?.samples = samples
                self?.rate = rate
            }
        }
    }

    /// `position`: 지금 귀에 들리는 곡 위치(초), `dt`: 지난 프레임부터 흐른 시간(초)
    func update(position: Double, dt: Double) {
        let center = Int(position * rate)
        let first = center - MusicWave.points / 2
        // 소리를 프레임마다 그대로 그리면 파형이 튀므로, 직전 모양과 가장 비슷한 자리를 고른다.
        var best = first
        var bestScore = -Float.infinity
        for offset in -MusicWave.search...MusicWave.search {
            var score: Float = 0
            for i in 0..<MusicWave.points { score += shape[i] * sample(first + offset + i) }
            if score > bestScore { (best, bestScore) = (first + offset, score) }
        }
        let follow = Float(1 - exp(-max(dt, 0) / 0.05))
        for i in 0..<MusicWave.points { shape[i] += (sample(best + i) - shape[i]) * follow }
        draw()
    }

    private func sample(_ index: Int) -> Float {
        samples.indices.contains(index) ? samples[index] : 0
    }

    private func draw() {
        let last = MusicWave.points - 1
        // SpriteKit은 거의 곧은 곡선을 군데군데 끊어 그린다. 작은 떨림은 눕히고, 다 누우면 직선 하나로 긋는다.
        let peak = CGFloat(vDSP.maximumMagnitude(shape)) * height
        let calm = min(max((peak - 1) / 1.5, 0), 1)
        let path = CGMutablePath()
        guard peak * calm > 0.7 else {
            path.move(to: CGPoint(x: -width / 2, y: 0))
            path.addLine(to: CGPoint(x: width / 2, y: 0))
            self.path = path
            return
        }
        func point(_ i: Int) -> CGPoint {
            let u = CGFloat(i) / CGFloat(last)
            // 양 끝은 잦아들어 판정선과 하나로 이어진다.
            let edge = sin(u * .pi)
            return CGPoint(x: (u - 0.5) * width, y: CGFloat(shape[i]) * edge * height * calm)
        }
        var previous = point(0)
        path.move(to: previous)
        for i in 1...last {
            let next = point(i)
            path.addQuadCurve(to: CGPoint(x: (previous.x + next.x) / 2, y: (previous.y + next.y) / 2),
                              control: previous)
            previous = next
        }
        path.addLine(to: previous)
        self.path = path
    }

    /// 곡 전체를 조금씩 읽어 저음만 남긴 파형(-1...1)으로 줄인다.
    private static func read(_ url: URL) -> ([Float], Double)? {
        let chunk = 32_768
        guard let file = try? AVAudioFile(forReading: url),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: AVAudioFrameCount(chunk)) else { return nil }
        var filter = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized,
                                 count: taps, isHalfWindow: false)
        filter = vDSP.divide(filter, vDSP.sum(filter))
        let channels = Int(file.processingFormat.channelCount)
        var result: [Float] = []
        result.reserveCapacity(Int(file.length) / stride + 1)
        // 앞 조각의 끝을 남겨서 조각 사이가 끊기지 않게 한다.
        var mono = [Float](repeating: 0, count: taps)
        while file.framePosition < file.length {
            guard (try? file.read(into: buffer)) != nil, buffer.frameLength > 0,
                  let data = buffer.floatChannelData else { break }
            let count = Int(buffer.frameLength)
            var mixed = [Float](repeating: 0, count: count)
            for channel in 0..<channels {
                vDSP.add(mixed, UnsafeBufferPointer(start: data[channel], count: count), result: &mixed)
            }
            mono.append(contentsOf: mixed)
            let outputs = (mono.count - taps) / stride
            guard outputs > 0 else { continue }
            var low = [Float](repeating: 0, count: outputs)
            vDSP_desamp(mono, vDSP_Stride(stride), filter, &low, vDSP_Length(outputs), vDSP_Length(taps))
            result.append(contentsOf: low)
            mono.removeFirst(outputs * stride)
        }
        // 곡마다 음량이 달라도 큰 소리가 비슷한 높이로 보이게 맞춘다. 조용한 구간은 그대로 작다.
        let levels = Swift.stride(from: 0, to: result.count, by: 16).map { abs(result[$0]) }.sorted()
        guard !levels.isEmpty else { return nil }
        let loud = max(levels[levels.count * 95 / 100], 0.01)
        return (result.map { tanh($0 / loud) }, file.processingFormat.sampleRate / Double(stride))
    }
}
