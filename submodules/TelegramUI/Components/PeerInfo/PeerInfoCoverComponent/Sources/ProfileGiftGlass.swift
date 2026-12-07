import Foundation
import UIKit
import Metal
import MetalEngine
import Display
import simd

private final class ProfileGiftBundleMarker: NSObject {
}

/// Telegram 13.3's liquid gift drop (macOS `ProfileGiftGlass`), drawn by its own shaders: the drop's back and
/// sparkles behind the gift (`body`), its surface and near sparkles over it (`front`), and the light the drops cast on
/// the avatar's rim (`rim`). The shaders ship prebuilt in `ProfileGiftShadersBundle` (one library for devices, one for
/// the simulator).
final class ProfileGiftDropLayer: MetalEngineSubjectLayer, MetalEngineSubject {
    struct Parameters: Equatable {
        var geometry: SIMD4<Float>
        var motion: SIMD4<Float>
        var pullSquash: SIMD4<Float>
        var tint: SIMD4<Float>
        var extra: SIMD4<Float>
    }

    enum Pass: String, CaseIterable {
        case body = "profileGiftDropBodyFragment"
        case front = "profileGiftDropFrontFragment"
        case rim = "profileGiftLightFragment"
    }

    private struct Renderer {
        let pipelines: [Pass: MTLRenderPipelineState]
        let emptyTexture: MTLTexture
    }

    private static let renderer: Renderer? = {
        guard MTLCreateSystemDefaultDevice() != nil else {
            return nil
        }
        let device = MetalEngine.shared.device
        let mainBundle = Bundle(for: ProfileGiftBundleMarker.self)
        guard let path = mainBundle.path(forResource: "ProfileGiftShadersBundle", ofType: "bundle"), let bundle = Bundle(path: path) else {
            return nil
        }
        #if targetEnvironment(simulator)
        let libraryName = "ProfileGiftSimulator"
        #else
        let libraryName = "ProfileGift"
        #endif
        guard let url = bundle.url(forResource: libraryName, withExtension: "metallib"), let library = try? device.makeLibrary(URL: url), let vertexFunction = library.makeFunction(name: "profileGiftDropVertex") else {
            return nil
        }
        var pipelines: [Pass: MTLRenderPipelineState] = [:]
        for pass in Pass.allCases {
            guard let fragmentFunction = library.makeFunction(name: pass.rawValue) else {
                return nil
            }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = vertexFunction
            descriptor.fragmentFunction = fragmentFunction
            guard let attachment = descriptor.colorAttachments[0] else {
                return nil
            }
            attachment.pixelFormat = .bgra8Unorm
            attachment.isBlendingEnabled = true
            attachment.sourceRGBBlendFactor = .one
            attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
            attachment.sourceAlphaBlendFactor = .one
            attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            guard let pipeline = MetalEngine.shared.pipelineCache.makeRenderPipelineState(descriptor: descriptor) else {
                return nil
            }
            pipelines[pass] = pipeline
        }
        let textureDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        guard let empty = device.makeTexture(descriptor: textureDescriptor) else {
            return nil
        }
        var pixel: UInt32 = 0
        empty.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &pixel, bytesPerRow: 4)
        return Renderer(pipelines: pipelines, emptyTexture: empty)
    }()

    private final class State: RenderToLayerState {
        let pipelineState: MTLRenderPipelineState

        required init?(device: MTLDevice) {
            guard let pipeline = ProfileGiftDropLayer.renderer?.pipelines[.body] else {
                return nil
            }
            self.pipelineState = pipeline
        }
    }

    static var isAvailable: Bool {
        return renderer != nil
    }

    var internalData: MetalEngineSubjectInternalData?
    private let pass: Pass
    private var parameters: Parameters?
    private var stars: [Float] = []
    private var symbol: MTLTexture?

    init(pass: Pass) {
        self.pass = pass
        super.init()
        self.isOpaque = false
        if pass == .rim {
            self.compositingFilter = "plusL"
        }
    }

    override init(layer: Any) {
        self.pass = (layer as? ProfileGiftDropLayer)?.pass ?? .body
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(frame: CGRect, parameters: Parameters, stars: [Float] = [], symbol: MTLTexture? = nil) {
        guard self.frame != frame || self.parameters != parameters || self.stars != stars || self.symbol !== symbol || self.contents == nil else {
            return
        }
        self.frame = frame
        self.parameters = parameters
        self.stars = stars
        self.symbol = symbol
        self.setNeedsUpdate()
    }

    func updateRim(frame: CGRect, radius: CGFloat, scale: CGFloat, lights: [Float]) {
        let center = SIMD4<Float>(Float(frame.width / 2.0), Float(frame.height / 2.0), Float(radius), Float(scale))
        let parameters = Parameters(geometry: center, motion: .zero, pullSquash: .zero, tint: .zero, extra: .zero)
        self.contentsScale = scale
        self.update(frame: frame, parameters: parameters, stars: lights)
    }

    func update(context: MetalEngineSubjectContext) {
        guard let parameters = self.parameters, !self.bounds.isEmpty else {
            return
        }
        let scale = CGFloat(parameters.geometry.w)
        let size = RenderSize(width: Int((self.bounds.width * scale).rounded()), height: Int((self.bounds.height * scale).rounded()))
        guard size.width > 0, size.height > 0 else {
            return
        }
        let stars = self.stars
        let pass = self.pass
        let symbol = self.symbol
        context.renderToLayer(spec: RenderLayerSpec(size: size, prefersDedicatedSurface: true), state: State.self, layer: self, commands: { encoder, placement in
            ProfileGiftDropLayer.draw(pass, encoder: encoder, rect: placement.effectiveRect, size: CGSize(width: size.width, height: size.height), parameters: parameters, stars: stars, symbol: symbol)
        })
    }

    func clear() {
        self.parameters = nil
        if self.contents != nil {
            self.releaseSurface()
        }
    }

    private static func draw(_ pass: Pass, encoder: MTLRenderCommandEncoder, rect: CGRect, size: CGSize, parameters: Parameters, stars: [Float], symbol: MTLTexture?) {
        guard let renderer = self.renderer, let pipeline = renderer.pipelines[pass] else {
            return
        }
        encoder.setRenderPipelineState(pipeline)
        var rect = SIMD4<Float>(Float(rect.minX), Float(rect.minY), Float(rect.width), Float(rect.height))
        var resolution = SIMD2<Float>(Float(size.width), Float(size.height))
        var parameters = parameters
        encoder.setVertexBytes(&rect, length: MemoryLayout.size(ofValue: rect), index: 0)
        encoder.setVertexBytes(&resolution, length: MemoryLayout.size(ofValue: resolution), index: 1)
        if pass == .rim {
            let radius = parameters.geometry.z
            let lightParameters = [SIMD4<Float>(parameters.geometry.x, parameters.geometry.y, radius, radius), SIMD4<Float>(parameters.geometry.w, 1.0, radius, 0.0)]
            lightParameters.withUnsafeBytes { data in
                if let baseAddress = data.baseAddress {
                    encoder.setFragmentBytes(baseAddress, length: data.count, index: 0)
                }
            }
        } else {
            encoder.setFragmentBytes(&parameters, length: MemoryLayout.size(ofValue: parameters), index: 0)
        }
        var count = Int32(stars.count)
        if stars.isEmpty {
            var empty: Float = 0.0
            encoder.setFragmentBytes(&empty, length: MemoryLayout<Float>.size, index: 1)
        } else {
            stars.withUnsafeBytes { data in
                if let baseAddress = data.baseAddress {
                    encoder.setFragmentBytes(baseAddress, length: data.count, index: 1)
                }
            }
        }
        encoder.setFragmentBytes(&count, length: MemoryLayout.size(ofValue: count), index: 2)
        if pass == .body || pass == .front {
            encoder.setFragmentTexture(symbol ?? renderer.emptyTexture, index: 0)
        }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    }

    /// The pattern symbol at three sizes side by side (64, 32 and 16 px), which the shader picks by the drawn size.
    static func symbolAtlas(_ image: CGImage) -> MTLTexture? {
        let width = 118
        let height = 64
        let bytesPerRow = width * 4
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = MetalEngine.shared.device.makeTexture(descriptor: descriptor), let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = context.data else {
            return nil
        }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        for (x, level) in [(0, 64), (66, 32), (100, 16)] {
            context.draw(image, in: CGRect(x: x, y: height - level, width: level, height: level))
        }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: data, bytesPerRow: bytesPerRow)
        return texture
    }
}

/// A gift's drop: its back and its surface around the gift's sticker.
final class ProfileGiftGlass {
    private let body: ProfileGiftDropLayer
    private let front: ProfileGiftDropLayer
    private let color: SIMD3<Float>
    private(set) var symbol: MTLTexture?

    init?(tint: UIColor) {
        guard ProfileGiftDropLayer.isAvailable else {
            return nil
        }
        self.body = ProfileGiftDropLayer(pass: .body)
        self.front = ProfileGiftDropLayer(pass: .front)
        var red: CGFloat = 1.0
        var green: CGFloat = 1.0
        var blue: CGFloat = 1.0
        var alpha: CGFloat = 1.0
        if !tint.getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
            red = 1.0
            green = 1.0
            blue = 1.0
        }
        self.color = SIMD3<Float>(Float(red), Float(green), Float(blue))
    }

    func attach(to host: CALayer, sticker: CALayer) {
        host.allowsGroupOpacity = true
        host.addSublayer(self.body)
        host.addSublayer(sticker)
        host.addSublayer(self.front)
    }

    func setSymbol(_ image: CGImage) -> Bool {
        guard self.symbol == nil, let atlas = ProfileGiftDropLayer.symbolAtlas(image) else {
            return false
        }
        self.symbol = atlas
        return true
    }

    func release() {
        self.body.clear()
        self.front.clear()
    }

    static func liquidPull(_ pull: CGSize, radius: CGFloat, orbitRadius: CGFloat) -> CGSize {
        let distance = hypot(pull.width, pull.height)
        guard distance > 0.01 else {
            return .zero
        }
        let factor = radius * 0.55 * tanh(distance / max(1.0, orbitRadius * 0.55)) / distance
        return CGSize(width: pull.width * factor, height: pull.height * factor)
    }

    static func topClearance(radius: CGFloat, moment: ProfileOrbitMoment) -> CGFloat {
        let pull = self.liquidPull(moment.pull, radius: radius, orbitRadius: moment.radius)
        let dent = hypot(moment.squash.width, moment.squash.height)
        return radius * (1.2 + 0.18 * dent) + 1.7 * abs(pull.height) + 4.0
    }

    func update(radius: CGFloat, scale: CGFloat, time: Double, moment: ProfileOrbitMoment, stars: [Float]) {
        let center = CGPoint(x: radius, y: radius)
        let pull = ProfileGiftGlass.liquidPull(moment.pull, radius: radius, orbitRadius: moment.radius)
        let grow = min(max(moment.grow, 0.0), 1.0)
        let halfSide = ((radius * 1.22 + 1.2 * hypot(pull.width, pull.height) + 24.0) / 8.0).rounded(.up) * 8.0
        let frame = CGRect(x: center.x - halfSide, y: center.y - halfSide, width: halfSide * 2.0, height: halfSide * 2.0)
        let parameters = ProfileGiftDropLayer.Parameters(
            geometry: SIMD4<Float>(Float(halfSide), Float(halfSide), Float(radius), Float(scale)),
            motion: SIMD4<Float>(
                Float(time.truncatingRemainder(dividingBy: 3600.0)),
                Float((time * 0.9).truncatingRemainder(dividingBy: 3600.0)),
                Float(1.05 * (1.0 - 0.45 * grow) * moment.liquid),
                Float(0.08 * min(max(-moment.z / 100.0, 0.0), 1.0))
            ),
            pullSquash: SIMD4<Float>(Float(pull.width), Float(pull.height), Float(moment.squash.width), Float(moment.squash.height)),
            tint: SIMD4<Float>(self.color.x, self.color.y, self.color.z, Float(1.0 + min(max(moment.grow, 0.0), 1.2))),
            extra: SIMD4<Float>(Float(min(moment.glow, 1.4)), self.symbol == nil ? 0.0 : 1.0, 0.0, 0.0)
        )
        self.body.contentsScale = scale
        self.front.contentsScale = scale
        self.body.update(frame: frame, parameters: parameters, stars: stars, symbol: self.symbol)
        self.front.update(frame: frame, parameters: parameters, stars: stars, symbol: self.symbol)
    }
}
