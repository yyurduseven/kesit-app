import AppKit
import Metal

/// A picture of layers as the graphics processor makes them, without a window: for the drawings and the checks. `CALayer.render`
/// can't draw a frozen screen's surface, nor enlarge it as the magnifier does. In daily use nothing here runs.
@MainActor
enum LayerPicture {
    /// `layer` may belong to no window. The picture has `scale` pixels for each point; nothing is under the layers but black.
    static func take(_ layer: CALayer, scale: CGFloat) -> CGImage? {
        let size = layer.bounds.size, width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        description.usage = [.renderTarget, .shaderRead]
        description.storageMode = .managed
        guard width > 0, height > 0, let device = MTLCreateSystemDefaultDevice(), let texture = device.makeTexture(descriptor: description),
              let queue = device.makeCommandQueue(), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let renderer = CARenderer(mtlTexture: texture, options: [kCARendererColorSpace: space, kCARendererMetalCommandQueue: queue])
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let root = CALayer()
        root.frame = CGRect(x: 0, y: 0, width: width, height: height)
        root.backgroundColor = CGColor(gray: 0, alpha: 1)
        let holder = CALayer()
        holder.anchorPoint = .zero
        holder.bounds = CGRect(origin: .zero, size: size)
        holder.position = .zero
        holder.transform = CATransform3DMakeScale(scale, scale, 1)
        let parent = layer.superlayer, place = layer.frame
        layer.frame = CGRect(origin: .zero, size: size)
        holder.addSublayer(layer)
        root.addSublayer(holder)
        renderer.layer = root
        renderer.bounds = root.frame
        CATransaction.commit()
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        guard let commands = queue.makeCommandBuffer(), let copy = commands.makeBlitCommandEncoder() else { return nil }
        copy.synchronize(resource: texture)
        copy.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        renderer.layer = nil
        layer.removeFromSuperlayer()
        layer.frame = place
        parent?.addSublayer(layer)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), let data = context.data else { return nil }
        // The renderer's first row is the lowest one.
        for row in 0..<height { texture.getBytes(data + (height - 1 - row) * context.bytesPerRow, bytesPerRow: context.bytesPerRow, from: MTLRegionMake2D(0, row, width, 1), mipmapLevel: 0) }
        return context.makeImage()
    }
}
