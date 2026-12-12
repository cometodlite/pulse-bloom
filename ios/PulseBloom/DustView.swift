import MetalKit

/// 화면 조각을 가루로 흩었다가 다시 모은다.
/// 화면을 찍은 그림이 디스크 쪽부터 얼룩지듯 부서지고, 떨어져 나온 알갱이가 저마다 소용돌이를 타고 날아간다.
/// 알갱이의 자리는 시각 하나로 정해지므로, 시각을 거꾸로 돌리면 그대로 다시 모인다.
final class DustView: UIView, MTKViewDelegate {
    private struct Kit {
        let device: MTLDevice
        let queue: MTLCommandQueue
        let picture: MTLRenderPipelineState
        let grains: MTLRenderPipelineState
    }

    /// 셰이더는 앱에서 한 번만 만든다. 만들지 못하는 기기에서는 nil.
    private static let kit: Kit? = {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: shader, options: nil) else { return nil }
        func pipeline(_ vertex: String, _ fragment: String) -> MTLRenderPipelineState? {
            let about = MTLRenderPipelineDescriptor()
            about.vertexFunction = library.makeFunction(name: vertex)
            about.fragmentFunction = library.makeFunction(name: fragment)
            let color = about.colorAttachments[0]!
            color.pixelFormat = .bgra8Unorm
            color.isBlendingEnabled = true
            color.sourceRGBBlendFactor = .one
            color.sourceAlphaBlendFactor = .one
            color.destinationRGBBlendFactor = .oneMinusSourceAlpha
            color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try? device.makeRenderPipelineState(descriptor: about)
        }
        guard let picture = pipeline("pictureVertex", "pictureFragment"),
              let grains = pipeline("grainVertex", "grainFragment") else { return nil }
        return Kit(device: device, queue: queue, picture: picture, grains: grains)
    }()

    /// 처음 흩을 때 멈칫하지 않게 셰이더를 미리 만들어 둔다.
    static func prepare() {
        DispatchQueue.global(qos: .utility).async { _ = kit }
    }

    private let kit: Kit
    private let canvas: MTKView
    private let texture: MTLTexture
    private var uniforms: [SIMD4<Float>]
    private let grainCount: Int

    /// 흩어진 정도(초)와, 시각이 흐르는 빠르기. 모을 때는 음수.
    private var time: Float = 0
    private var rate: Float = 0
    private let length: Float = 2.7
    private var lastDraw: CFTimeInterval = 0
    private var gathered: (() -> Void)?

    /// `views`가 지금 보이는 모습을 찍는다. 부른 쪽에서 원래 뷰를 숨기면 된다.
    /// - Parameters:
    ///   - center: 가루가 감아 도는 중심 (`container` 좌표)
    ///   - tints: 가루에 섞이는 물감 색
    init?(of views: [UIView], in container: UIView, around center: CGPoint, tints: [UIColor]) {
        let frames = views.filter { !$0.isHidden && $0.alpha > 0.01 && $0.bounds.width > 0 }
            .map { ($0, $0.convert($0.bounds, to: container)) }
        let size = container.bounds.size
        let scale = container.traitCollection.displayScale
        let width = Int(size.width * scale), height = Int(size.height * scale)
        guard let kit = Self.kit, let first = frames.first, width > 0, height > 0 else { return nil }
        self.kit = kit

        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.preferredRange = .standard
        let shot = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            for (view, frame) in frames { view.drawHierarchy(in: frame, afterScreenUpdates: false) }
        }
        let about = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height,
                                                             mipmapped: false)
        var pixels = [UInt32](repeating: 0, count: width * height)
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let image = shot.cgImage, let texture = kit.device.makeTexture(descriptor: about),
              pixels.withUnsafeMutableBytes({ buffer -> Bool in
                  guard let cg = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                           bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                           bitmapInfo: info) else { return false }
                  cg.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                  texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                                  withBytes: buffer.baseAddress!, bytesPerRow: width * 4)
                  return true
              }) else { return nil }
        self.texture = texture

        // 알갱이는 1pt 간격으로, 그림이 있는 곳에만 놓는다.
        let area = frames.dropFirst().reduce(first.1) { $0.union($1.1) }
            .intersection(CGRect(origin: .zero, size: size)).integral
        let columns = Int(area.width), rows = Int(area.height)
        grainCount = columns * rows
        let far = [CGPoint(x: area.minX, y: area.minY), CGPoint(x: area.maxX, y: area.minY),
                   CGPoint(x: area.minX, y: area.maxY), CGPoint(x: area.maxX, y: area.maxY)]
            .map { hypot($0.x - center.x, $0.y - center.y) }.max() ?? 1
        func color(_ index: Int) -> SIMD4<Float> {
            var (r, g, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
            (tints.indices.contains(index) ? tints[index] : Theme.ink).getRed(&r, green: &g, blue: &b, alpha: &a)
            return SIMD4(Float(r), Float(g), Float(b), 1)
        }
        uniforms = [
            SIMD4(Float(size.width), Float(size.height), Float(area.minX), Float(area.minY)),
            SIMD4(Float(columns), Float(rows), Float(scale), 0),
            SIMD4(Float(center.x), Float(center.y), Float(far), 0),
            color(0), color(1),
        ]
        canvas = MTKView(frame: container.bounds, device: kit.device)
        super.init(frame: container.bounds)

        isUserInteractionEnabled = false
        canvas.colorPixelFormat = .bgra8Unorm
        canvas.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        canvas.isOpaque = false
        canvas.backgroundColor = .clear
        (canvas.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        canvas.isPaused = true
        canvas.enableSetNeedsDisplay = false
        canvas.delegate = self
        addSubview(canvas)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// 화면에 붙인 뒤에 부른다.
    func scatter() {
        // 첫 장은 원래 뷰가 숨는 순간과 정확히 같이 나타나야 깜빡이지 않는다.
        canvas.presentsWithTransaction = true
        canvas.draw()
        canvas.presentsWithTransaction = false
        run(at: 1)
    }

    /// 흩어지던 중이면 그 자리에서부터 다시 모인다.
    func gather(completion: @escaping () -> Void) {
        gathered = completion
        run(at: -2.6)
    }

    private func run(at rate: Float) {
        self.rate = rate
        lastDraw = CACurrentMediaTime()
        canvas.isPaused = false
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        if rate != 0 {
            let now = CACurrentMediaTime()
            // 다 모일 즈음에는 살짝 느려져 사뿐히 내려앉는다.
            let pace = rate < 0 ? rate * (0.35 + 0.65 * min(time / 1.2, 1)) : rate
            time = min(max(time + Float(min(now - lastDraw, 1.0 / 30)) * pace, 0), length)
            lastDraw = now
        }
        uniforms[1].w = time
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let buffer = kit.queue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        let bytes = uniforms.count * MemoryLayout<SIMD4<Float>>.stride
        encoder.setVertexBytes(uniforms, length: bytes, index: 0)
        encoder.setFragmentBytes(uniforms, length: bytes, index: 0)
        encoder.setVertexTexture(texture, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.setRenderPipelineState(kit.picture)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        if time > 0 {
            encoder.setRenderPipelineState(kit.grains)
            encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: grainCount)
        }
        encoder.endEncoding()
        if view.presentsWithTransaction {
            buffer.commit()
            buffer.waitUntilScheduled()
            drawable.present()
        } else {
            buffer.present(drawable)
            buffer.commit()
        }

        if rate > 0, time >= length {
            view.isPaused = true
        } else if rate < 0, time <= 0 {
            view.isPaused = true
            let done = gathered
            gathered = nil
            DispatchQueue.main.async { done?() }
        }
    }

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float2 view; float2 origin;
        float2 grid; float scale; float time;
        float2 center; float far; float pad;
        float4 tintA; float4 tintB;
    };

    static float hash(float2 p) {
        float3 q = fract(float3(p.xyx) * 0.1031);
        q += dot(q, q.yzx + 33.33);
        return fract((q.x + q.y) * q.z);
    }

    static float noise(float2 p) {
        float2 i = floor(p), f = fract(p);
        f = f * f * (3 - 2 * f);
        return mix(mix(hash(i), hash(i + float2(1, 0)), f.x),
                   mix(hash(i + float2(0, 1)), hash(i + float2(1, 1)), f.x), f.y);
    }

    // 소용돌이치는 바람 (어디서도 뭉치지 않는다)
    static float2 curl(float2 p) {
        const float e = 0.12;
        float x = noise(p + float2(0, e)) - noise(p - float2(0, e));
        float y = noise(p + float2(e, 0)) - noise(p - float2(e, 0));
        return float2(x, -y) / (2 * e);
    }

    // 그 자리가 부서지는 시각. 디스크 가까이부터, 물감 번진 자국처럼 들쭉날쭉하게.
    static float release(float2 cell, constant Uniforms &u) {
        float away = distance(cell, u.center) / u.far;
        float stain = noise(cell / 46) * 0.6 + noise(cell / 17 + 9) * 0.28 + noise(cell / 6 + 31) * 0.12;
        return max(away * 0.5 + (stain - 0.28) * 0.75, 0.0) + 0.02 + hash(cell + 7) * 0.12;
    }

    struct PictureOut { float4 position [[position]]; float2 point; };

    vertex PictureOut pictureVertex(uint id [[vertex_id]], constant Uniforms &u [[buffer(0)]]) {
        float2 corner = float2(id & 1, id >> 1);
        PictureOut out;
        out.position = float4(corner.x * 2 - 1, 1 - corner.y * 2, 0, 1);
        out.point = corner * u.view;
        return out;
    }

    // 아직 부서지지 않은 자리만 원래 그림 그대로 보인다.
    fragment float4 pictureFragment(PictureOut in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                                    texture2d<float> picture [[texture(0)]]) {
        if (u.time > 0 && release(floor(in.point), u) < u.time) discard_fragment();
        constexpr sampler near(filter::nearest);
        return picture.sample(near, in.point / u.view);
    }

    struct GrainOut { float4 position [[position]]; float size [[point_size]]; float4 color; float soft; };

    vertex GrainOut grainVertex(uint id [[vertex_id]], constant Uniforms &u [[buffer(0)]],
                                texture2d<float> picture [[texture(0)]]) {
        GrainOut out;
        out.position = float4(-4, -4, 0, 1);
        out.size = 1;
        out.color = float4(0);
        out.soft = 0;
        uint columns = uint(u.grid.x);
        float2 cell = u.origin + float2(id % columns, id / columns);
        float born = release(cell, u);
        if (born >= u.time) return out;
        float luck = hash(cell + 91), other = hash(cell.yx + 173);
        float life = 0.6 + 0.8 * luck * luck + 0.2 * other;
        float age = (u.time - born) / life;
        if (age >= 1) return out;
        constexpr sampler smooth(filter::linear);
        float4 color = picture.sample(smooth, (cell + 0.5) / u.view, level(0));
        if (color.a < 0.02) return out;

        // 처음엔 머뭇거리다가 바람을 타고, 끝에서 다시 느려진다.
        float travel = pow(age, 1.6) * (1.9 - 0.9 * age) * (0.45 + 0.85 * other);
        float2 p = cell + 0.5;
        const int steps = 9;
        for (int i = 0; i < steps; i++) {
            float2 out_ = p - u.center;
            float2 around = float2(-out_.y, out_.x) / max(length(out_), 40.0);
            float2 wind = curl(p / 88 + float2(0, u.time * 0.2)) * 105 + curl(p / 30 + 17) * 20
                        + around * 165 - out_ * 0.22 + float2(0, -30);
            p += wind * travel / steps;
        }
        p += (float2(luck, other) - 0.5) * 26 * travel;

        // 대부분은 고운 가루, 드물게 큰 물감 방울
        float kind = hash(cell * 1.7 + 41);
        bool drop = kind < 0.0035;
        float size = drop ? 1.0 + (2.0 + 4.0 * other) * smoothstep(0.0, 0.3, age) : 1.0 + 0.7 * luck * smoothstep(0.0, 0.25, age);
        size *= 1 - 0.55 * smoothstep(0.5, 1.0, age);
        float fade = 1 - smoothstep(0.35, 1.0, age);
        if (kind < 0.11) {
            float4 tint = float4(mix(u.tintA, u.tintB, other).rgb, 1) * (drop ? 0.5 : 0.8);
            color = mix(color, tint, smoothstep(0.0, 0.2, age) * max(color.a, 0.6));
        }
        out.position = float4(p.x / u.view.x * 2 - 1, 1 - p.y / u.view.y * 2, 0, 1);
        out.size = max(size * u.scale, 1.0);
        out.color = color * fade;
        out.soft = smoothstep(0.02, 0.15, age);
        return out;
    }

    fragment float4 grainFragment(GrainOut in [[stage_in]], float2 at [[point_coord]]) {
        float edge = 1 - smoothstep(0.32, 0.5, distance(at, float2(0.5)));
        return in.color * mix(1.0, edge, in.soft);
    }
    """
}
