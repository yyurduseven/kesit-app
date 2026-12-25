@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import KesitFilm

/// The recorder's way into the file, with made-up pictures of one gray each. Nothing of a screen is recorded.
@Suite(.serialized) struct RecorderTests {
    private static let width = 320, height = 200

    private func project() -> FilmProject {
        FilmProject(folder: FileManager.default.temporaryDirectory.appendingPathComponent("KesitKayit-\(UUID().uuidString).\(FilmProject.ext)", isDirectory: true))
    }

    private func time(_ seconds: Double) -> CMTime { CMTime(seconds: 1000 + seconds, preferredTimescale: 600_000) }

    /// As ScreenCaptureKit gives them: brightness first, then the colors, in the video's range.
    private func picture(_ gray: UInt8) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, Self.width, Self.height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        let buffer = try #require(made)
        CVPixelBufferLockBaseAddress(buffer, [])
        for plane in 0..<2 {
            memset(CVPixelBufferGetBaseAddressOfPlane(buffer, plane), Int32(plane == 0 ? gray : 128), CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) * CVPixelBufferGetHeightOfPlane(buffer, plane))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    /// The gray of each picture in the file, with its time from the first one.
    private func recorded(_ file: URL) async throws -> [(time: Double, gray: Int)] {
        let asset = AVURLAsset(url: file), track = try #require(try await asset.loadTracks(withMediaType: .video).first), reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        reader.add(output)
        reader.startReading()
        var pictures: [(Double, Int)] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            let gray = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.load(fromByteOffset: CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) * 100 + 160, as: UInt8.self)
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
            pictures.append((CMSampleBufferGetPresentationTimeStamp(sample).seconds, Int(gray)))
        }
        return pictures
    }

    /// A digit appears on a still screen, once. The picture says when it was shown and arrives a little later; the picture
    /// that fills the stillness may have come in between.
    @Test func aSingleChangeAfterStillnessIsKept() async throws {
        let project = project(), recorder = FilmRecorder(project: project), old = try picture(60), new = try picture(200)
        defer { try? FileManager.default.removeItem(at: project.folder) }
        try recorder.open(width: Self.width, height: Self.height, scale: 1, sound: .off)
        recorder.onQueue {
            recorder.add(old, at: time(0))
            recorder.fill(at: time(0.6))
            recorder.add(new, at: time(0.59))
        }
        for step in 1...4 {
            try await Task.sleep(for: .milliseconds(20))
            recorder.onQueue { recorder.fill(at: time(0.6 + 0.6 * Double(step))) }
        }
        let outcome = try await recorder.close(at: time(3.2)), pictures = try await recorded(project.video)
        #expect(abs(outcome.duration - 3.2) < 0.001)
        #expect(pictures.first.map { abs($0.gray - 60) < 4 } == true && pictures.last.map { abs($0.gray - 200) < 4 } == true, "\(pictures)")
        // At its own moment; if the encoder was busy just then, with the next picture that fills the stillness.
        #expect(pictures.first { $0.gray > 150 }.map { $0.time < 1 } == true, "\(pictures)")
    }

    /// With the disk full the clock went on counting, and what was recorded until then was thrown away with the pointer's way.
    @Test func aWriterThatFailsIsNoticedAtOnce() async throws {
        let project = project(), told = Told(), recorder = FilmRecorder(project: project) { told.add() }, gray = try picture(90)
        defer { try? FileManager.default.removeItem(at: project.folder) }
        let writer = try recorder.open(width: Self.width, height: Self.height, scale: 1, sound: .off)
        recorder.onQueue { recorder.add(gray, at: time(0)) }
        writer.cancelWriting()
        recorder.onQueue {
            for step in 1...5 { recorder.add(gray, at: time(Double(step) / 60)) }
        }
        #expect(told.count == 1)
        await #expect(throws: (any Error).self) { try await recorder.close(at: time(1)) }
        #expect(FileManager.default.fileExists(atPath: project.folder.appendingPathComponent("imlec.json").path))
    }

    /// The recorder is killed in the middle: what lies in the folder at that moment is a film with its pointer and its zooms.
    /// The way was once written only at the end.
    @Test func aRecordingCutOffIsStillAFilm() async throws {
        let project = project(), recorder = FilmRecorder(project: project), gray = try picture(120)
        let left = FilmProject(folder: project.folder.deletingPathExtension().appendingPathExtension("yarim.\(FilmProject.ext)"))
        defer { for folder in [project.folder, left.folder] { try? FileManager.default.removeItem(at: folder) } }
        try recorder.open(width: Self.width, height: Self.height, scale: 1, sound: .off)
        recorder.watch.setArea(CGRect(x: 0, y: 0, width: 100, height: 100))
        recorder.watch.note(CGPoint(x: 10, y: 10), at: time(0).seconds)
        // Before the first picture there is no time to count from, and nothing to write.
        recorder.noteNow(at: time(0))
        #expect(!FileManager.default.fileExists(atPath: project.folder.appendingPathComponent("imlec.json").path))
        for step in 0...50 {
            recorder.onQueue { recorder.add(gray, at: time(Double(step) / 10)) }
            try await Task.sleep(for: .milliseconds(8))
        }
        recorder.watch.note(CGPoint(x: 70, y: 30), at: time(1.9).seconds)
        recorder.watch.click(CGPoint(x: 70, y: 30), at: time(2).seconds)
        recorder.watch.release(at: time(2.1).seconds)
        recorder.noteNow(at: time(5))
        try await Task.sleep(for: .milliseconds(300))
        try FileManager.default.copyItem(at: project.folder, to: left.folder)
        let clicks = left.track().clicks
        #expect(clicks.count == 1 && clicks.first.map { abs($0.time - 2) < 0.01 && abs($0.x - 0.7) < 0.001 && abs($0.y - 0.3) < 0.001 } == true, "\(clicks)")
        let (duration, zooms) = try await MainActor.run { Task { let model = try await FilmModel(project: left); return (model.duration, model.edit.zooms.count) } }.value
        #expect(duration > 2.5 && zooms == 1, "\(duration) sn, \(zooms) yakınlaşma")
        // The end is written last; a note that comes after it changes nothing.
        recorder.watch.click(CGPoint(x: 20, y: 80), at: time(4).seconds)
        _ = try await recorder.close(at: time(5.2))
        recorder.noteNow(at: time(3))
        #expect(project.track().clicks.count == 2)
    }

    private final class Told: @unchecked Sendable {
        private let lock = NSLock()
        private var times = 0
        var count: Int { lock.withLock { times } }
        func add() { lock.withLock { times += 1 } }
    }
}
