import CoreGraphics
import Foundation
import Testing
@testable import KesitFilm

private let picture = CGSize(width: 3024, height: 1964)

/// A pointer that crosses the picture with a trembling hand and clicks twice on the way.
private func shaky() -> PointerTrack {
    let samples = (0...600).map { index -> PointerTrack.Sample in
        let time = Double(index) / 60
        return .init(time: time, x: 0.1 + 0.08 * time + 0.004 * sin(time * 40), y: 0.5 + 0.004 * cos(time * 37))
    }
    var track = PointerTrack(samples: samples)
    track.clicks = [3.0, 7.0].map { .init(time: $0, x: track.position(at: $0)!.x, y: track.position(at: $0)!.y) }
    return track
}

@Suite struct PointerTests {
    @Test func aStandingPointerStaysAndThenMoves() {
        let track = PointerTrack(samples: [.init(time: 0, x: 0.2, y: 0.2), .init(time: 5, x: 0.6, y: 0.2)])
        #expect(track.position(at: 3)!.x == 0.2 && track.position(at: 5)!.x == 0.6 && track.position(at: 9)!.x == 0.6)
        #expect(PointerTrack().position(at: 1) == nil)
    }

    @Test func smoothingTakesTheTremblingAway() {
        let track = shaky(), calm = SmoothPointer(track, duration: 10, amount: 0.6), raw = SmoothPointer(track, duration: 10, amount: 0)
        func shake(_ pointer: SmoothPointer) -> Double {
            stride(from: 4.0, to: 6.0, by: 1 / 60).map { t in
                let a = pointer.position(at: t - 1 / 60), b = pointer.position(at: t), c = pointer.position(at: t + 1 / 60)
                return hypot(a.x - 2 * b.x + c.x, a.y - 2 * b.y + c.y)
            }.reduce(0, +)
        }
        #expect(shake(calm) < 0.1 * shake(raw))
    }

    @Test(arguments: [0.0, 0.3, 1.0]) func everyClickLandsWhereItWas(amount: Double) {
        let track = shaky(), pointer = SmoothPointer(track, duration: 10, amount: amount)
        for click in track.clicks {
            let place = pointer.position(at: click.time)
            #expect(hypot(place.x - click.x, place.y - click.y) < 0.0005)
        }
    }

    @Test func theRecordingCountsFromItsFirstPictureAndForgetsTheStopClick() {
        let watch = PointerWatch()
        watch.setArea(CGRect(x: 100, y: 50, width: 200, height: 100))
        watch.note(CGPoint(x: 150, y: 75), at: 99)
        watch.began(at: 100)
        watch.note(CGPoint(x: 200, y: 100), at: 101)
        watch.click(CGPoint(x: 200, y: 100), at: 101)
        watch.release(at: 101.2)
        watch.click(CGPoint(x: 290, y: 60), at: 104.7)
        let track = watch.track(until: 105 - 100)
        #expect(track.samples == [.init(time: 0, x: 0.25, y: 0.25), .init(time: 1, x: 0.5, y: 0.5)])
        #expect(track.clicks.count == 1 && track.clicks[0].x == 0.5 && abs(track.clicks[0].time - 1) < 1e-9 && abs(track.clicks[0].end - 1.2) < 1e-9)
        #expect(PointerWatch.events.isDisjoint(with: [.keyDown, .keyUp, .flagsChanged]))
    }

    @Test func nothingAboutKeysIsStored() throws {
        let track = PointerTrack(samples: [.init(time: 0, x: 0, y: 0)], clicks: [.init(time: 1, x: 0, y: 0)])
        let text = String(decoding: try JSONEncoder().encode(track), as: UTF8.self)
        let names = Set(text.matches(of: /"([a-z]+)":/).map { String($0.1) })
        #expect(names == ["samples", "clicks", "time", "x", "y", "shape", "end"])
    }
}

@Suite struct PointerRestTests {
    /// Clicks at 1 and rests until it moves at 5; clicks at 6 and moves on half a second later; clicks at 8 and stays.
    private func track() -> PointerTrack {
        PointerTrack(samples: [.init(time: 0, x: 0.2, y: 0.2), .init(time: 0.9, x: 0.5, y: 0.5), .init(time: 3, x: 0.501, y: 0.5), .init(time: 5, x: 0.52, y: 0.5),
                               .init(time: 5.8, x: 0.7, y: 0.6), .init(time: 6.6, x: 0.72, y: 0.6), .init(time: 7.5, x: 0.3, y: 0.8)],
                     clicks: [.init(time: 1, x: 0.5, y: 0.5), .init(time: 6, x: 0.7, y: 0.6), .init(time: 8, x: 0.3, y: 0.8)])
    }

    @Test func itFadesWhereItClickedAndIsBackBeforeItMoves() {
        let rests = PointerRests(track())
        #expect(rests.opacity(at: 0.95) == 1 && rests.opacity(at: 1.4) == 1)
        #expect(rests.opacity(at: 1.6) < 1 && rests.opacity(at: 1.6) > 0)
        // Trembling at 3 is not a movement.
        #expect(rests.opacity(at: 2) == 0 && rests.opacity(at: 3.5) == 0 && rests.opacity(at: 4.6) == 0)
        #expect(rests.opacity(at: 4.95) == 1 && rests.opacity(at: 5.5) == 1)
    }

    @Test func aShortPauseIsNoFlickerAndTheLastRestLasts() {
        let rests = PointerRests(track())
        #expect(stride(from: 5.1, to: 8, by: 0.02).allSatisfy { rests.opacity(at: $0) == 1 })
        #expect(rests.opacity(at: 9) == 0 && rests.opacity(at: 60) == 0)
    }

    @Test func itNeverJumps() {
        let rests = PointerRests(track())
        let steps = (1..<720).map { abs(rests.opacity(at: Double($0) / 60) - rests.opacity(at: Double($0 - 1) / 60)) }
        #expect(steps.max()! < 0.12)
    }

    @Test func restingWithoutAClickItStays() {
        let rests = PointerRests(PointerTrack(samples: [.init(time: 0, x: 0.5, y: 0.5)]))
        #expect(rests.opacity(at: 10) == 1)
    }

    @Test func theEditorCanTurnItOff() {
        var edit = FilmEdit()
        #expect(edit.hidesStillPointer)
        func opacity() -> Double? { FilmPlan(edit: edit, track: track(), picture: picture, duration: 12).pointer(at: 10)?.opacity }
        #expect(opacity() == nil)
        edit.hidesStillPointer = false
        #expect(opacity() == 1)
    }

    /// An edit as an earlier version saved it.
    @Test func filmsOfOlderVersionsOpenWithTheirChanges() throws {
        let saved = #"{"zooms":[],"trimStart":1.9,"trimEnd":22,"margin":0.1,"corner":0.018,"shadow":0.6,"pointerSize":2.2,"smoothing":0.6,"hidesPointer":false,"fills":true,"backdrop":{"color":{"_0":{"red":1,"green":0,"blue":0}}},"format":{"width":1080,"height":1920,"rate":60,"codec":"h264"}}"#
        let edit = try JSONDecoder().decode(FilmEdit.self, from: Data(saved.utf8))
        #expect(edit.trimStart == 1.9 && edit.trimEnd == 22 && edit.margin == 0.1 && edit.pointerSize == 2.2 && edit.fills && edit.format.height == 1920)
        #expect(edit.backdrop == .color(FilmColor(1, 0, 0)) && edit.hidesStillPointer)
    }
}

@Suite struct ZoomTests {
    @Test func clicksBecomeZoomsAndNeighborsShareOne() {
        let clicks = [2.0, 3.5, 9.0].map { PointerTrack.Click(time: $0, x: 0.5, y: 0.5) } + [.init(time: 15, x: 1.4, y: 0.5)]
        let zooms = AutoZoom.zooms(for: clicks, duration: 20)
        #expect(zooms.count == 2)
        #expect(zooms[0].start == 2 - AutoZoom.before && abs(zooms[0].end - (3.6 + AutoZoom.after)) < 1e-9)
        #expect(zooms.allSatisfy(\.followsPointer) && zip(zooms, zooms.dropFirst()).allSatisfy { $0.end <= $1.start })
        #expect(AutoZoom.zooms(for: [], duration: 20).isEmpty)
        #expect(AutoZoom.zooms(for: clicks, duration: 2.1).allSatisfy { $0.end <= 2.1 })
    }

    @Test func draggingStopsAtNeighborsAndEnds() {
        var zooms = [Zoom(start: 1, end: 3), Zoom(start: 5, end: 7)]
        zooms.place(zooms[0].id, start: 4, end: 6, duration: 10)
        #expect(zooms[0].start == 3 && zooms[0].end == 5)
        zooms.place(zooms[0].id, start: -2, end: 0, duration: 10)
        #expect(zooms[0].start == 0 && zooms[0].end == 2)
        zooms.place(zooms[1].id, start: 5, end: 12, duration: 10)
        #expect(zooms[1].end == 10)
        zooms.place(zooms[1].id, start: 9.9, end: 10, duration: 10)
        #expect(abs(zooms[1].start - (10 - Zoom.shortest)) < 1e-9)
        #expect(zooms.space(at: 1, duration: 10) == nil && zooms.space(at: 5, duration: 10)?.contains(5) == true)
    }

    @Test func theFilmHasExactlyItsPictures() {
        var edit = FilmEdit()
        #expect(edit.frameCount(of: 30) == 1800)
        edit.trimStart = 2
        edit.trimEnd = 12.5
        #expect(edit.frameCount(of: 30) == 630 && edit.kept(of: 30) == 2...12.5)
        edit.trimEnd = 1
        #expect(edit.frameCount(of: 30) >= 1)
    }

    @Test func anEditSurvivesBeingSaved() throws {
        var edit = FilmEdit()
        edit.zooms = [Zoom(start: 1, end: 2, x: 0.3, y: 0.4)]
        edit.backdrop = .picture("arka.png")
        #expect(try JSONDecoder().decode(FilmEdit.self, from: JSONEncoder().encode(edit)) == edit)
    }
}

@Suite struct CameraTests {
    private func plan(_ change: (inout FilmEdit) -> Void = { _ in }) -> FilmPlan {
        var edit = FilmEdit()
        let track = shaky()
        edit.zooms = AutoZoom.zooms(for: track.clicks, duration: 10)
        change(&edit)
        return FilmPlan(edit: edit, track: track, picture: picture, duration: 10)
    }

    @Test func theWholePictureIsSeenWithItsMarginWithoutZoom() {
        let plan = plan { $0.zooms = [] }, frame = plan.frame(at: 5)
        #expect(abs(frame.width / frame.height - picture.width / picture.height) < 0.001)
        #expect(abs(frame.minY - plan.layout.margin) < 0.5 && abs(frame.midX - 960) < 0.5)
    }

    @Test func theCameraMovesSoftly() {
        let plan = plan()
        var last = plan.frame(at: 0), speed = 0.0, most = 0.0, jolt = 0.0
        for index in 1..<600 {
            let frame = plan.frame(at: Double(index) / 60), now = max(abs(frame.minX - last.minX), abs(frame.maxX - last.maxX), abs(frame.minY - last.minY), abs(frame.maxY - last.maxY))
            most = max(most, now)
            jolt = max(jolt, abs(now - speed))
            (last, speed) = (frame, now)
        }
        // In a film 1920 wide: no picture more than 60 pixels from the one before, and no sudden start or stop.
        #expect(most < 60 && jolt < 14, "en hızlı \(most), en sert \(jolt)")
    }

    @Test func atAClickTheZoomHasArrivedAndTheClickIsInView() {
        for size in [FilmFormat(width: 1920, height: 1080), .init(width: 1080, height: 1920), .init(width: 1080, height: 1080)] {
            for fills in [false, true] {
                let plan = plan { $0.format = size; $0.fills = fills }
                for click in shaky().clicks {
                    #expect(plan.camera(at: click.time).scale > 1.85)
                    let frame = plan.frame(at: click.time), place = CGPoint(x: frame.minX + click.x * frame.width, y: frame.minY + click.y * frame.height)
                    #expect(CGRect(origin: .zero, size: size.size).insetBy(dx: size.size.width * 0.1, dy: size.size.height * 0.1).contains(place), "\(size.width)×\(size.height) \(fills): \(place)")
                }
            }
        }
    }

    @Test func fillingLeavesNoGapsEver() {
        let plan = plan { $0.fills = true; $0.format = .init(width: 1080, height: 1920) }
        for index in 0..<600 {
            let frame = plan.frame(at: Double(index) / 60)
            #expect(frame.minX <= 0.01 && frame.minY <= 0.01 && frame.maxX >= 1079.99 && frame.maxY >= 1919.99)
        }
    }

    @Test func aFixedZoomLooksWhereItWasPut() {
        let plan = plan { $0.zooms = [Zoom(start: 1, end: 9, scale: 3, x: 0.7, y: 0.3)] }, frame = plan.frame(at: 6)
        #expect(abs((960 - frame.minX) / frame.width - 0.7) < 0.001 && abs((540 - frame.minY) / frame.height - 0.3) < 0.001 && abs(plan.camera(at: 6).scale - 3) < 0.001)
    }

    @Test func thePointerGivesAtAClickAndFadesOutside() {
        let plan = plan()
        #expect(plan.pointer(at: 5)!.press == 1 && plan.pointer(at: 3.05)!.press < 0.85)
        let away = FilmPlan(edit: FilmEdit(), track: PointerTrack(samples: [.init(time: 0, x: 1.5, y: 0.5)]), picture: picture, duration: 1)
        #expect(away.pointer(at: 0.5) == nil)
    }
}
