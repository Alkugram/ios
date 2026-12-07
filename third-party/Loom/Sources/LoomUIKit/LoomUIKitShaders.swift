#if canImport(UIKit)
import UIKit
import Metal
import QuartzCore
import LoomCore

// Loom's built-in shaders on iOS. Upstream compiles Metal ahead of time with `xcrun metal` on macOS; here the
// built-in source is compiled once at run time with `MTLDevice.makeLibrary(source:)`, off the main thread.
// Every document gets the 11 curated built-ins. A document rendered at app trust may also carry its own `shader`
// blocks: they compile into a library of that document (a precompiled `shaderLibrary` in its meta when it has one),
// with the same header. Plugins run at user trust, where the compiler already refuses such blocks and the view
// never compiles any.
// Without a Metal device, while the library compiles, or when it fails, a shaded view is simply drawn plain:
// nothing is logged and nothing is retried.

final class LoomShaderLibrary {
    static let shared = LoomShaderLibrary()

    let device: MTLDevice? = MTLCreateSystemDefaultDevice()
    private(set) lazy var queue: MTLCommandQueue? = device?.makeCommandQueue()
    private var library: MTLLibrary?
    private var failed = false
    private var compiling = false
    private var waiters: [() -> Void] = []
    private var pipelines: [String: MTLRenderPipelineState] = [:]
    /// Shaders switched off for going over their GPU budget three frames in a row.
    var tripped = Set<String>()
    private(set) lazy var placeholder: MTLTexture? = {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        return device?.makeTexture(descriptor: d)
    }()

    var isAvailable: Bool { device != nil && !failed }

    /// The pipeline for a built-in, or nil while the library compiles (then `ready` runs once it has).
    func pipeline(_ name: String, document: Int? = nil, ready: @escaping () -> Void) -> MTLRenderPipelineState? {
        if !LoomShaderCode.curated.contains(name) {
            guard let document else { return nil }
            return documentPipeline(name, key: document, ready: ready)
        }
        guard let device, !failed, !tripped.contains(name) else { return nil }
        if let p = pipelines[name] { return p }
        guard let library else {
            waiters.append(ready)
            compile(device)
            return nil
        }
        guard let vertex = library.makeFunction(name: "loom_shader_vertex"), let fragment = library.makeFunction(name: "loom_\(name)") else { return nil }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = vertex
        d.fragmentFunction = fragment
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let p = try? device.makeRenderPipelineState(descriptor: d) else { return nil }
        pipelines[name] = p
        return p
    }

    // MARK: Document shaders (app trust)

    private var documentLibraries: [Int: MTLLibrary] = [:]
    private var documentOrder: [Int] = []
    private var documentWaiters: [Int: [() -> Void]] = [:]
    private var documentFailed = Set<Int>()

    /// Starts compiling a document's own shaders and returns the key its pipelines go by; nil when it has none.
    func documentLibrary(meta: LoomRecord, ready: @escaping () -> Void) -> Int? {
        let infos = LoomShaderCode.shaders(in: meta)
        guard let device, !infos.isEmpty else { return nil }
        let program = LoomShaderCode.program(infos)
        var h = Hasher()
        h.combine(program)
        let key = h.finalize()
        if documentLibraries[key] != nil || documentFailed.contains(key) { return key }
        if documentWaiters[key] != nil { documentWaiters[key]?.append(ready); return key }
        if let encoded = meta["shaderLibrary"]?.text, let data = Data(base64Encoded: encoded) {
            let dispatch = data.withUnsafeBytes { DispatchData(bytes: $0) }
            if let lib = try? device.makeLibrary(data: dispatch as __DispatchData) {
                store(lib, key)
                return key
            }
        }
        documentWaiters[key] = [ready]
        let options = MTLCompileOptions()
        options.fastMathEnabled = true
        device.makeLibrary(source: program, options: options) { lib, _ in
            DispatchQueue.main.async {
                if let lib { self.store(lib, key) } else { self.documentFailed.insert(key) }
                let w = self.documentWaiters.removeValue(forKey: key) ?? []
                if lib != nil { w.forEach { $0() } }
            }
        }
        return key
    }

    private func store(_ lib: MTLLibrary, _ key: Int) {
        documentLibraries[key] = lib
        documentOrder.append(key)
        while documentOrder.count > 8 {
            let old = documentOrder.removeFirst()
            documentLibraries[old] = nil
            pipelines = pipelines.filter { !$0.key.hasPrefix("\(old):") }
        }
    }

    private func documentPipeline(_ name: String, key: Int, ready: @escaping () -> Void) -> MTLRenderPipelineState? {
        let cacheKey = "\(key):\(name)"
        guard let device, !failed, !tripped.contains(cacheKey), !documentFailed.contains(key) else { return nil }
        if let p = pipelines[cacheKey] { return p }
        guard let doc = documentLibraries[key] else { documentWaiters[key]?.append(ready); return nil }
        // The vertex stage comes from the built-in library.
        guard let library else {
            waiters.append(ready)
            compile(device)
            return nil
        }
        guard let vertex = library.makeFunction(name: "loom_shader_vertex"), let fragment = doc.makeFunction(name: name) else { return nil }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = vertex
        d.fragmentFunction = fragment
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let p = try? device.makeRenderPipelineState(descriptor: d) else { return nil }
        pipelines[cacheKey] = p
        return p
    }

    private func compile(_ device: MTLDevice) {
        guard !compiling else { return }
        compiling = true
        let options = MTLCompileOptions()
        options.fastMathEnabled = true
        device.makeLibrary(source: LoomShaderLibrary.source, options: options) { library, _ in
            DispatchQueue.main.async {
                self.compiling = false
                if let library { self.library = library } else { self.failed = true }
                let w = self.waiters
                self.waiters = []
                if library != nil { w.forEach { $0() } }
            }
        }
    }

    func texture(from image: CGImage) -> MTLTexture? {
        guard let device else { return nil }
        let w = image.width, h = image.height
        guard w > 0, h > 0, w <= 4096, h <= 4096 else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        d.usage = .shaderRead
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let ok = bytes.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w * 4)
        return t
    }

    // LoomShaderHeader.metal + LoomShaders.metal from LoomUI, inlined (no #include at run time).
    static let source = #"""
    #include <metal_stdlib>
    using namespace metal;
    struct LoomUniforms { float2 size; float time; float scale; float4 args[8]; };
    struct LoomContent {
        texture2d<half> texture;
        float scale;
        half4 sample(float2 position) const {
            constexpr sampler s(coord::pixel, filter::linear, address::clamp_to_zero);
            return texture.sample(s, position * scale);
        }
    };
    static inline __attribute__((unused)) half4 loom_color(float4 c) { return half4(half3(c.rgb * c.a), half(c.a)); }
    static inline __attribute__((unused)) float loom_arg(constant LoomUniforms &u, int i, float fallback) { return u.args[i].x != 0 ? u.args[i].x : fallback; }
    #define LOOM_FRAGMENT(NAME) \
    fragment half4 NAME(float4 loom_frag [[position]], constant LoomUniforms &u [[buffer(0)]], texture2d<half> loom_texture [[texture(0)]])
    #define LOOM_COLOR_EFFECT(NAME) \
    static half4 NAME##_body(float2 position, half4 color, constant LoomUniforms &u); \
    LOOM_FRAGMENT(NAME) { LoomContent c = { loom_texture, u.scale }; float2 p = loom_frag.xy / u.scale; return NAME##_body(p, c.sample(p), u); } \
    static half4 NAME##_body(float2 position, half4 color, constant LoomUniforms &u)
    #define LOOM_DISTORTION_EFFECT(NAME) \
    static float2 NAME##_body(float2 position, constant LoomUniforms &u); \
    LOOM_FRAGMENT(NAME) { LoomContent c = { loom_texture, u.scale }; return c.sample(NAME##_body(loom_frag.xy / u.scale, u)); } \
    static float2 NAME##_body(float2 position, constant LoomUniforms &u)
    #define LOOM_LAYER_EFFECT(NAME) \
    static half4 NAME##_body(float2 position, LoomContent layer, constant LoomUniforms &u); \
    LOOM_FRAGMENT(NAME) { LoomContent c = { loom_texture, u.scale }; return NAME##_body(loom_frag.xy / u.scale, c, u); } \
    static half4 NAME##_body(float2 position, LoomContent layer, constant LoomUniforms &u)
    #define LOOM_FILL(NAME) \
    static half4 NAME##_body(float2 position, constant LoomUniforms &u); \
    LOOM_FRAGMENT(NAME) { return NAME##_body(loom_frag.xy / u.scale, u); } \
    static half4 NAME##_body(float2 position, constant LoomUniforms &u)

    struct LoomVertexOut { float4 position [[position]]; };
    vertex LoomVertexOut loom_shader_vertex(uint vid [[vertex_id]]) {
        float2 corners[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
        LoomVertexOut out; out.position = float4(corners[vid], 0, 1); return out;
    }
    LOOM_COLOR_EFFECT(loom_identity) { return color; }
    LOOM_COLOR_EFFECT(loom_grayscale) {
        half amount = half(clamp(u.args[0].x, 0.0, 1.0));
        half g = dot(color.rgb, half3(0.2126h, 0.7152h, 0.0722h));
        return half4(mix(color.rgb, half3(g), amount), color.a);
    }
    LOOM_COLOR_EFFECT(loom_tint) {
        half4 tint = loom_color(u.args[0]);
        half amount = half(clamp(loom_arg(u, 1, 1.0), 0.0, 1.0));
        return half4(mix(color.rgb, tint.rgb * color.a, amount), color.a);
    }
    LOOM_COLOR_EFFECT(loom_shimmer) {
        float period = loom_arg(u, 2, 1.6);
        float width = loom_arg(u, 1, 0.35);
        half4 highlight = u.args[0].w > 0 ? loom_color(u.args[0]) : half4(1);
        float slant = 0.3;
        float x = (position.x + position.y * slant) / max(1.0, u.size.x + u.size.y * slant);
        float t = fract(u.time / period) * (1.0 + 2.0 * width) - width;
        float k = 1.0 - smoothstep(0.0, width, abs(x - t));
        half3 rgb = min(color.rgb + highlight.rgb * half(k * 0.6) * color.a, half3(color.a));
        return half4(rgb, color.a);
    }
    LOOM_DISTORTION_EFFECT(loom_wave) {
        float amplitude = loom_arg(u, 0, 4.0);
        float wavelength = loom_arg(u, 1, 40.0);
        float speed = loom_arg(u, 2, 2.0);
        return position + float2(0, sin(position.x / wavelength * 6.2831853 + u.time * speed) * amplitude);
    }
    LOOM_LAYER_EFFECT(loom_ripple) {
        float2 origin = u.args[0].z > 0 ? u.args[0].xy : u.size * 0.5;
        float amplitude = loom_arg(u, 1, 12.0);
        float frequency = loom_arg(u, 2, 15.0);
        float decay = loom_arg(u, 3, 8.0);
        float speed = loom_arg(u, 4, 1200.0);
        float period = loom_arg(u, 5, 1.2);
        float elapsed = fmod(u.time, period);
        float distance = length(position - origin);
        float t = max(0.0, elapsed - distance / speed);
        float rippleAmount = amplitude * sin(frequency * t) * exp(-decay * t);
        float2 n = distance > 0 ? normalize(position - origin) : float2(0);
        half4 color = layer.sample(position + rippleAmount * n);
        color.rgb += 0.3h * half(rippleAmount / amplitude) * color.a;
        return half4(clamp(color.rgb, half3(0), half3(color.a)), color.a);
    }
    LOOM_LAYER_EFFECT(loom_pixellate) {
        float cell = loom_arg(u, 0, 6.0);
        return layer.sample((floor(position / cell) + 0.5) * cell);
    }
    LOOM_FILL(loom_aurora) {
        float2 uv = position / max(u.size, float2(1));
        float t = u.time * loom_arg(u, 3, 0.4);
        half4 a = u.args[0].w > 0 ? loom_color(u.args[0]) : half4(0.36h, 0.32h, 0.96h, 1.0h);
        half4 b = u.args[1].w > 0 ? loom_color(u.args[1]) : half4(0.85h, 0.30h, 0.75h, 1.0h);
        half4 c = u.args[2].w > 0 ? loom_color(u.args[2]) : half4(0.20h, 0.70h, 0.95h, 1.0h);
        float w1 = 0.5 + 0.5 * sin(uv.x * 3.1 + t * 1.3 + sin(uv.y * 2.3 + t));
        float w2 = 0.5 + 0.5 * sin(uv.y * 3.7 - t * 0.9 + sin(uv.x * 1.9 - t * 1.1));
        half4 m = mix(a, b, half(w1));
        return mix(m, c, half(w2 * 0.6));
    }
    LOOM_LAYER_EFFECT(loom_glow) {
        half4 glow = u.args[0].w > 0 ? loom_color(u.args[0]) : half4(1);
        float radius = clamp(loom_arg(u, 1, 6.0), 1.0, 24.0);
        float strength = clamp(loom_arg(u, 2, 0.8), 0.0, 2.0);
        half4 color = layer.sample(position);
        float a = 0; float total = 0;
        for (int ring = 1; ring <= 3; ring++) {
            float r = radius * float(ring) / 3.0;
            float w = 1.0 - float(ring - 1) * 0.3;
            for (int i = 0; i < 12; i++) {
                float angle = (float(i) + float(ring) * 0.5) * 0.5235988;
                a += float(layer.sample(position + float2(cos(angle), sin(angle)) * r).a) * w;
                total += w;
            }
        }
        half halo = half(min(1.0, a / total * strength * 1.5));
        return color + glow * (halo * (1.0h - color.a));
    }
    LOOM_COLOR_EFFECT(loom_noise) {
        float amount = clamp(loom_arg(u, 0, 0.08), 0.0, 1.0);
        float2 cell = floor(position * u.scale);
        float n = fract(sin(dot(cell + floor(u.time * 24.0), float2(12.9898, 78.233))) * 43758.5453) - 0.5;
        half3 rgb = clamp(color.rgb + half(n * amount) * color.a, half3(0), half3(color.a));
        return half4(rgb, color.a);
    }
    LOOM_FILL(loom_gradient) {
        half4 a = u.args[0].w > 0 ? loom_color(u.args[0]) : half4(0.36h, 0.32h, 0.96h, 1.0h);
        half4 b = u.args[1].w > 0 ? loom_color(u.args[1]) : half4(0.85h, 0.30h, 0.75h, 1.0h);
        float angle = loom_arg(u, 2, 90.0) * 0.0174533;
        float2 uv = position / max(u.size, float2(1)) - 0.5;
        float k = clamp(dot(uv, float2(sin(angle), -cos(angle))) + 0.5, 0.0, 1.0);
        return mix(a, b, half(k));
    }
    """#
}

/// One shaded element: a CAMetalLayer that draws the shader. A fill (`MetalView`) is a sublayer of the
/// element's layer; an effect sits beside the element's layer, which is captured into a texture and hidden.
final class LoomShaderState {
    let metal = CAMetalLayer()
    var name = ""
    var document: Int?
    var args = [Float](repeating: 0, count: 32)
    var animated = false
    var fill = false
    var texture: MTLTexture?
    var captureKey: AnyHashable?
    var start = CACurrentMediaTime()
    var budget: Double = 0.002
    var overBudget = 0
    var disabled = false
    weak var owner: CALayer?

    init() {
        metal.device = LoomShaderLibrary.shared.device
        metal.pixelFormat = .bgra8Unorm
        metal.framebufferOnly = true
        metal.isOpaque = false
        metal.contentsGravity = .resize
        metal.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "frame": NSNull(), "transform": NSNull(), "opacity": NSNull()]
    }

    static func pack(_ values: [Value], theme: LoomUIKitTheme, bounded: Bool) -> [Float] {
        var out = [Float](repeating: 0, count: 32)
        for (i, v) in values.prefix(8).enumerated() {
            switch v {
            case .int, .double, .bool:
                out[i * 4] = Float(v.asDouble ?? 0)
            case let .list(items):
                for (j, item) in items.prefix(4).enumerated() { out[i * 4 + j] = Float(item.asDouble ?? 0) }
            case .string:
                if let c = theme.resolve(ColorRef(v)), let srgb = c.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil), let comps = srgb.components, comps.count >= 4 {
                    for j in 0..<4 { out[i * 4 + j] = Float(comps[j]) }
                }
            default: break
            }
        }
        if bounded {
            let m = LoomShaderCode.maxUntrustedArgument
            out = out.map { $0.isFinite ? max(-m, min(m, $0)) : 0 }
        }
        return out
    }

    /// Draws one frame; false when the shader cannot draw (then the plain view is shown).
    @discardableResult
    func draw(size: CGSize, scale: CGFloat) -> Bool {
        let lib = LoomShaderLibrary.shared
        guard !disabled, let queue = lib.queue, let pipeline = lib.pipeline(name, document: document, ready: {}) else { return false }
        let pw = Int((size.width * scale).rounded(.up)), ph = Int((size.height * scale).rounded(.up))
        guard pw > 0, ph > 0, pw <= 4096, ph <= 4096 else { return false }
        if !fill && texture == nil { return false }
        metal.contentsScale = scale
        let drawable = CGSize(width: pw, height: ph)
        if metal.drawableSize != drawable { metal.drawableSize = drawable }
        guard let next = metal.nextDrawable(), let buffer = queue.makeCommandBuffer() else { return false }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = next.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        let time = animated ? Float((CACurrentMediaTime() - start).truncatingRemainder(dividingBy: 3600)) : 0
        var uniforms = [Float(size.width), Float(size.height), time, Float(scale)] + args
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: uniforms.count * MemoryLayout<Float>.size, index: 0)
        encoder.setFragmentTexture(fill ? lib.placeholder : texture, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        let key = document.map { "\($0):\(name)" } ?? name
        buffer.addCompletedHandler { [weak self] b in
            let t = b.gpuEndTime - b.gpuStartTime
            guard t > 0 else { return }
            DispatchQueue.main.async {
                guard let self else { return }
                if t > self.budget { self.overBudget += 1 } else { self.overBudget = 0 }
                if self.overBudget >= 3 { LoomShaderLibrary.shared.tripped.insert(key); self.disabled = true }
            }
        }
        buffer.commit()
        next.present()
        return true
    }
}
#endif
