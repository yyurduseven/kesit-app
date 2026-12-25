import CoreGraphics
import CoreText
import Foundation
import KesitCore
import NaturalLanguage
import Vision

/// What a picture says.
public struct ReadText: Codable, Equatable, Sendable {
    /// In reading order, with the links of QR codes after it.
    public var text: String
    public var lines: Int
    public var links: [String]
}

/// Reads the text and the QR codes in a picture with macOS's own recognizer, on this Mac.
public enum TextReader {
    /// Asked once in each short-lived reader.
    static let languages = ReadingLanguages(preferred: Locale.preferredLanguages, supported: supported)

    static var supported: [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        return (try? request.supportedRecognitionLanguages()) ?? ReadingLanguages.always
    }

    /// Loads what reading needs by reading a word made here.
    public static func prepare() {
        let size = CGSize(width: 320, height: 80)
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Işık 12", attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 36, nil)]))
        context.textPosition = CGPoint(x: 30, y: 28)
        CTLineDraw(line, context)
        if let image = context.makeImage() { _ = try? read(image, scale: 2) }
    }

    /// `scale`: pixels per point. Text from an ordinary display is small, so it is read at twice its size.
    public static func read(_ image: CGImage, scale: CGFloat) throws -> ReadText { try read(image, scale: scale, corrects: true) }

    static func read(_ image: CGImage, scale: CGFloat, corrects: Bool, languages: ReadingLanguages = languages) throws -> ReadText {
        let picture = scale < 1.5 ? enlarged(image) ?? image : image
        let text = VNRecognizeTextRequest(), codes = VNDetectBarcodesRequest()
        text.recognitionLevel = .accurate
        text.recognitionLanguages = languages.codes
        text.automaticallyDetectsLanguage = languages.needsDetection
        text.usesLanguageCorrection = corrects
        codes.symbologies = [.qr, .microQR, .aztec, .dataMatrix]
        try VNImageRequestHandler(cgImage: picture).perform([text, codes])

        let size = CGSize(width: picture.width, height: picture.height)
        /// From Vision's unit square (origin at the bottom left) to pixels from the top left.
        func pixels(_ box: CGRect) -> CGRect {
            CGRect(x: box.minX * size.width, y: (1 - box.maxY) * size.height, width: box.width * size.width, height: box.height * size.height)
        }
        let found = (codes.results ?? []).filter { $0.payloadStringValue?.isEmpty == false }.sorted { $0.boundingBox.maxY > $1.boundingBox.maxY }
        let codeAreas = found.map { pixels($0.boundingBox) }
        var links: [String] = []
        for link in found.compactMap(\.payloadStringValue) where !links.contains(link) { links.append(link) }

        let pieces = (text.results ?? []).compactMap { result -> TextLayout.Piece? in
            guard let string = result.topCandidates(1).first?.string else { return nil }
            let box = pixels(result.boundingBox)
            // The pattern of a code is not text.
            return codeAreas.contains { $0.contains(CGPoint(x: box.midX, y: box.midY)) } ? nil : TextLayout.Piece(string, box)
        }
        let isTurkish = language(of: pieces.map(\.text).joined(separator: "\n"), among: languages) == .turkish
        let repaired = languages.isRomanian ? pieces : pieces.map { piece -> TextLayout.Piece in
            let line = TurkishText.withoutLookalikes(piece.text)
            guard TurkishText.looksTurkish(line) || isTurkish && language(of: line, among: languages) == .turkish else { return .init(line, piece.box) }
            return .init(TurkishText.repair(line), piece.box)
        }
        let arranged = TextLayout.arrange(repaired)
        return ReadText(text: ([arranged] + links).filter { !$0.isEmpty }.joined(separator: "\n"), lines: TextLayout.lineCount(arranged), links: links)
    }

    private static func language(of text: String, among languages: ReadingLanguages) -> NLLanguage? {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = languages.constraints
        recognizer.processString(text)
        return recognizer.dominantLanguage
    }

    private static func enlarged(_ image: CGImage) -> CGImage? {
        guard let context = CGContext(data: nil, width: image.width * 2, height: image.height * 2, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width * 2, height: image.height * 2))
        return context.makeImage()
    }
}
