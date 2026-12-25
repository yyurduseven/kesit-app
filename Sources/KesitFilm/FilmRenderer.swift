import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import Metal

/// Draws one picture of the film on the graphics chip: the backdrop, the shadow, the recorded picture with its round
/// corners, and the pointer. The editor's preview and the export use the same one, so they look alike.
public final class FilmRenderer: @unchecked Sendable {
    public enum Trouble: Error { case noGraphics, noTexture }

    public let device: any MTLDevice
    let queue: any MTLCommandQueue
    private let scene: any MTLRenderPipelineState
    private let pointer: any MTLRenderPipelineState
    private let sampler: any MTLSamplerState
    private var cache: CVMetalTextureCache?
    private var pointers: [PointerTrack.Shape: (texture: any MTLTexture, picture: PointerPictures.Picture)] = [:]
    private let blank: any MTLTexture
    /// The backdrop picture, once read.
    private var backdrop: (name: String, texture: any MTLTexture)?
    /// Where the backdrop picture lies. The editor moves it along when the film is renamed.
    var folder: URL?

    public static let pixelFormat = MTLPixelFormat.bgra8Unorm

    public init(folder: URL? = nil) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw Trouble.noGraphics }
        (self.device, self.queue, self.folder) = (device, queue, folder)
        let library = try device.makeLibrary(source: Self.shaders, options: nil)
        func pipeline(_ vertex: String, _ fragment: String, blends: Bool) throws -> any MTLRenderPipelineState {
            let description = MTLRenderPipelineDescriptor()
            description.vertexFunction = library.makeFunction(name: vertex)
            description.fragmentFunction = library.makeFunction(name: fragment)
            let target = description.colorAttachments[0]!
            target.pixelFormat = Self.pixelFormat
            if blends {
                target.isBlendingEnabled = true
                (target.sourceRGBBlendFactor, target.destinationRGBBlendFactor) = (.one, .oneMinusSourceAlpha)
                (target.sourceAlphaBlendFactor, target.destinationAlphaBlendFactor) = (.one, .oneMinusSourceAlpha)
            }
            return try device.makeRenderPipelineState(descriptor: description)
        }
        scene = try pipeline("whole", "scene", blends: false)
        pointer = try pipeline("placed", "pointer", blends: true)
        let sampling = MTLSamplerDescriptor()
        (sampling.minFilter, sampling.magFilter, sampling.mipFilter) = (.linear, .linear, .linear)
        (sampling.sAddressMode, sampling.tAddressMode) = (.clampToEdge, .clampToEdge)
        sampling.maxAnisotropy = 4
        let one = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.pixelFormat, width: 1, height: 1, mipmapped: false)
        guard let sampler = device.makeSamplerState(descriptor: sampling), let blank = device.makeTexture(descriptor: one),
              CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) == kCVReturnSuccess else { throw Trouble.noGraphics }
        (self.sampler, self.blank) = (sampler, blank)
        for shape in [PointerTrack.Shape.arrow, .hand, .text] {
            let picture = PointerPictures.picture(shape)
            pointers[shape] = (try texture(of: picture.image), picture)
        }
    }

    /// The memory of a decoded or an output picture as a texture, without copying it. Keep the result until the drawing
    /// is done.
    public func texture(for buffer: CVPixelBuffer) throws -> CVMetalTexture {
        var made: CVMetalTexture?
        guard let cache, CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer, nil, Self.pixelFormat, CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 0, &made) == kCVReturnSuccess,
              let made else { throw Trouble.noTexture }
        return made
    }

    /// A picture with smaller copies of itself.
    private func texture(of image: CGImage) throws -> any MTLTexture {
        let width = image.width, height = image.height
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.pixelFormat, width: width, height: height, mipmapped: true)
        guard let texture = device.makeTexture(descriptor: description),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() else { throw Trouble.noTexture }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: context.data!, bytesPerRow: width * 4)
        blit.generateMipmaps(for: texture)
        blit.endEncoding()
        commands.commit()
        return texture
    }

    private func backdropPicture(_ name: String) -> (any MTLTexture)? {
        if backdrop?.name == name { return backdrop?.texture }
        guard let folder, let source = CGImageSourceCreateWithURL(folder.appendingPathComponent(name) as CFURL, nil),
              // No film is larger than 4K, so no backdrop has to be.
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                          kCGImageSourceThumbnailMaxPixelSize: 4096] as CFDictionary),
              let made = try? texture(of: image) else { return nil }
        backdrop = (name, made)
        return made
    }

    private struct Scene {
        var canvas: SIMD2<Float>
        var origin: SIMD2<Float>
        var size: SIMD2<Float>
        var source: SIMD2<Float>
        var first: SIMD4<Float>
        var second: SIMD4<Float>
        var backdrop: SIMD2<Float>
        var corner: Float
        var shadow: Float
        var spread: Float
        var hasPicture: Float
    }

    private struct Placed {
        var canvas: SIMD2<Float>
        var origin: SIMD2<Float>
        var size: SIMD2<Float>
        var opacity: Float
        var unused: Float = 0
    }

    /// Draws the film's picture at `time` seconds of the recording. `picture` is the recorded one; nil leaves its place
    /// empty.
    public func draw(_ plan: FilmPlan, at time: Double, picture: (any MTLTexture)?, to target: any MTLTexture, with commands: any MTLCommandBuffer) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        let canvas = plan.layout.canvas, edit = plan.edit, frame = plan.frame(at: time), camera = plan.camera(at: time), shorter = min(canvas.width, canvas.height)
        func color(_ color: FilmColor) -> SIMD4<Float> { SIMD4(Float(color.red), Float(color.green), Float(color.blue), 1) }
        var colors = (SIMD4<Float>(0, 0, 0, 1), SIMD4<Float>(0, 0, 0, 1)), behind: (any MTLTexture)?
        switch edit.backdrop {
        case let .color(one): colors = (color(one), color(one))
        case let .gradient(first, second): colors = (color(first), color(second))
        case let .picture(name): behind = backdropPicture(name)
        }
        var values = Scene(
            canvas: SIMD2(Float(canvas.width), Float(canvas.height)), origin: SIMD2(Float(frame.minX), Float(frame.minY)), size: SIMD2(Float(frame.width), Float(frame.height)),
            source: SIMD2(Float(picture?.width ?? 1), Float(picture?.height ?? 1)), first: colors.0, second: colors.1,
            backdrop: SIMD2(Float(behind?.width ?? 0), Float(behind?.height ?? 0)),
            // Corners and shadow belong to the picture and grow with it.
            corner: edit.fills ? 0 : Float(shorter * edit.corner * camera.scale), shadow: edit.fills ? 0 : Float(edit.shadow),
            spread: Float(shorter * 0.035 * camera.scale), hasPicture: picture == nil ? 0 : 1)
        encoder.setRenderPipelineState(scene)
        encoder.setFragmentBytes(&values, length: MemoryLayout<Scene>.stride, index: 0)
        encoder.setFragmentTexture(picture ?? blank, index: 0)
        encoder.setFragmentTexture(behind ?? blank, index: 1)
        encoder.setFragmentSamplerState(sampler, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)

        if let state = plan.pointer(at: time), let (texture, drawing) = pointers[state.shape] {
            // In points of the recorded screen, then as large as the picture is shown.
            let factor = frame.width / max(1, plan.pointWidth) * edit.pointerSize * state.press
            let tip = CGPoint(x: frame.minX + state.x * frame.width, y: frame.minY + state.y * frame.height)
            var place = Placed(canvas: values.canvas, origin: SIMD2(Float(tip.x - drawing.tip.x * factor), Float(tip.y - drawing.tip.y * factor)),
                               size: SIMD2(Float(drawing.size.width * factor), Float(drawing.size.height * factor)), opacity: Float(state.opacity))
            encoder.setRenderPipelineState(pointer)
            encoder.setVertexBytes(&place, length: MemoryLayout<Placed>.stride, index: 0)
            encoder.setFragmentBytes(&place, length: MemoryLayout<Placed>.stride, index: 0)
            encoder.setFragmentTexture(texture, index: 0)
            encoder.setFragmentSamplerState(sampler, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.endEncoding()
    }

    private static let shaders = """
    #include <metal_stdlib>
    using namespace metal;

    struct Scene {
        float2 canvas, origin, size, source;
        float4 first, second;
        float2 backdrop;
        float corner, shadow, spread, hasPicture;
    };
    struct Placed { float2 canvas, origin, size; float opacity, unused; };
    struct Spot { float4 position [[position]]; float2 at; };

    vertex Spot whole(uint id [[vertex_id]]) {
        float2 corner = float2(id & 1, id >> 1);
        return { float4(corner.x * 2 - 1, 1 - corner.y * 2, 0, 1), corner };
    }

    vertex Spot placed(uint id [[vertex_id]], constant Placed &p [[buffer(0)]]) {
        float2 corner = float2(id & 1, id >> 1), at = (p.origin + corner * p.size) / p.canvas;
        return { float4(at.x * 2 - 1, 1 - at.y * 2, 0, 1), corner };
    }

    // Distance to a rectangle with round corners; negative inside.
    float away(float2 p, float2 half_size, float radius) {
        float2 q = abs(p) - half_size + radius;
        return length(max(q, 0)) + min(max(q.x, q.y), 0.0) - radius;
    }

    // Catmull-Rom: letters stay sharp when the picture is enlarged.
    float weight(float x) {
        x = abs(x);
        return x < 1 ? (1.5 * x - 2.5) * x * x + 1 : x < 2 ? ((-0.5 * x + 2.5) * x - 4) * x + 2 : 0;
    }

    // The recorded picture at a place, taking in as many of its pixels as one pixel of the film covers. Thin lines neither
    // vanish nor flicker while the camera moves.
    float3 recorded(texture2d<float> picture, float2 at, float2 source, float2 shown) {
        float2 step = max(source / shown, 1.0), place = at * source - 0.5;
        step = min(step, 4.0);
        int2 low = int2(ceil(place - 2 * step)), high = int2(floor(place + 2 * step)), last = int2(source) - 1;
        float3 sum = 0;
        float total = 0;
        for (int y = low.y; y <= high.y; y++) {
            float down = weight((y - place.y) / step.y);
            for (int x = low.x; x <= high.x; x++) {
                float part = down * weight((x - place.x) / step.x);
                sum += part * picture.read(uint2(clamp(int2(x, y), int2(0), last))).rgb;
                total += part;
            }
        }
        return clamp(sum / total, 0.0, 1.0);
    }

    fragment float4 scene(Spot spot [[stage_in]], constant Scene &s [[buffer(0)]], texture2d<float> picture [[texture(0)]], texture2d<float> behind [[texture(1)]], sampler smooth [[sampler(0)]]) {
        float2 p = spot.at * s.canvas;
        float3 color;
        if (s.backdrop.x > 0) {
            // Fills the film; what is too much is cut off evenly.
            float factor = max(s.canvas.x / s.backdrop.x, s.canvas.y / s.backdrop.y);
            float2 size = s.backdrop * factor;
            color = behind.sample(smooth, (p - (s.canvas - size) / 2) / size).rgb;
        } else {
            color = mix(s.first.rgb, s.second.rgb, saturate((spot.at.x + spot.at.y) / 2));
            // A trace of noise, too little to see, keeps the gradient from showing steps.
            float noise = fract(sin(dot(floor(p), float2(12.9898, 78.233))) * 43758.5453) - 0.5;
            if (any(s.first.rgb != s.second.rgb)) color += noise / 255.0;
        }
        float2 half_size = s.size / 2, middle = s.origin + half_size;
        if (s.shadow > 0) {
            float near = away(p - middle - float2(0, s.spread * 0.55), half_size, s.corner + s.spread * 0.5);
            float soft = 1 - smoothstep(-s.spread * 1.6, s.spread * 1.9, near);
            color *= 1 - s.shadow * 0.62 * soft;
        }
        float edge = saturate(0.5 - away(p - middle, half_size, s.corner));
        if (edge > 0 && s.hasPicture > 0) {
            color = mix(color, recorded(picture, (p - s.origin) / s.size, s.source, s.size), edge);
        } else if (edge > 0) {
            color = mix(color, float3(0.1), edge);
        }
        return float4(color, 1);
    }

    fragment float4 pointer(Spot spot [[stage_in]], constant Placed &p [[buffer(0)]], texture2d<float> picture [[texture(0)]], sampler smooth [[sampler(0)]]) {
        return picture.sample(smooth, spot.at) * p.opacity;
    }
    """
}
