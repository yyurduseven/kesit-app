import AppKit
@preconcurrency import AVFoundation
import KesitCore
import KesitVideo

/// `-Denetim <folder>`: what can be checked without a window: a made-up screen goes through the same delivery as a real
/// capture, into files, the last captures and a pasteboard of its own. Scripts/check runs it.
@MainActor
enum HeadlessCheck {
    private static var failures = 0

    static func run(controller: CaptureController, menu: StatusMenu, folder: URL) {
        controller.showsPreview = false
        controller.engine.isTesting = true
        // Two runs at the same time once emptied each other's.
        controller.pasteboard = NSPasteboard(name: .init("com.kend.kesit.denetim-\(ProcessInfo.processInfo.processIdentifier)"))
        controller.recents = RecentCaptures(folder: folder.appendingPathComponent("son", isDirectory: true), waiting: folder.appendingPathComponent("bekleyen", isDirectory: true))
        var saves = folder.appendingPathComponent("kayit", isDirectory: true)
        controller.folder = { saves }
        let files = { (try? FileManager.default.contentsOfDirectory(at: saves, includingPropertiesForKeys: nil).map(\.lastPathComponent).sorted()) ?? [] }
        guard let screen = NSScreen.screens.first, let frozen = madeUpScreen(width: 600, height: 400) else {
            print("HATA   bu Mac'te ekran yok")
            exit(1)
        }
        let rect = CGRect(x: 40, y: 30, width: 320, height: 200)
        let counted = try? Data(contentsOf: AppSettings.usage.url)
        var uses: [UsageLog.Action] = []
        controller.onUse = { uses.append($0); _ = $1 }
        Task {
            // Copy.
            controller.pasteboard.clearContents()
            await controller.deliver(frozen, rect, scale: 2, copies: true, saves: false, screen: screen, origin: nil)
            check(isRight(pasted(controller), rect), "kopyala: pikseller panoda birebir")
            check(files().isEmpty && controller.recents.list().first?.cached != nil, "kopyala: klasöre dosya yazmıyor, son çekimlere giriyor")
            // Save.
            controller.pasteboard.clearContents()
            await controller.deliver(frozen, rect, scale: 2, copies: false, saves: true, screen: screen, origin: nil)
            check(files().count == 1 && pasted(controller) == nil, "kaydet: bir dosya yazıyor, panoya dokunmuyor")
            check(isRight(files().first.flatMap { NSBitmapImageRep(data: (try? Data(contentsOf: saves.appendingPathComponent($0))) ?? Data()) }, rect), "kaydet: dosyadaki pikseller birebir")
            check(controller.recents.list().allSatisfy { FileManager.default.fileExists(atPath: controller.recents.smallPicture(of: $0).path) }, "küçük resimler çekimle birlikte yazılıyor")
            // Again from the last captures.
            if let capture = controller.recents.list().last {
                controller.copyAgain(capture)
                for _ in 0..<200 where pasted(controller) == nil { try? await Task.sleep(for: .milliseconds(50)) }
                check(isRight(pasted(controller), rect), "son çekimlerden yeniden kopyalanıyor")
            }
            for _ in 0..<40 where uses.count < 3 { try? await Task.sleep(for: .milliseconds(50)) }
            check(uses == [.capture, .capture, .copy], "sayaç: iki çekim, bir yeniden kopyalama (\(uses.map(\.rawValue)))")
            // A drawing on the saved one, as its process leaves it.
            uses = []
            if let capture = controller.recents.list().first(where: { $0.saved != nil }), let place = capture.saved {
                let drawn = folder.appendingPathComponent("cizim.png")
                if let image = frozen.crop(rect) { _ = PNG.write(image, scale: 2, to: drawn) }
                await controller.finishDrawing(drawn, on: capture, copies: false, screen: screen, origin: nil)
                check(uses == [.annotate] && files().count == 1 && FileManager.default.fileExists(atPath: place.path), "sayaç: çizim bir çizim, yeni çekim değil (\(uses.map(\.rawValue)))")
            } else { check(false, "kaydedilen çekim listede yok") }
            uses = []
            // Text, straight from the screen and from a file, then a picture without any.
            let said = "Işıl İzmir'e gidiyor\nÇay 45,00 TL"
            if let page = page(said, width: 700, height: 200) {
                let whole = CGRect(x: 0, y: 0, width: 700, height: 200), piece = PictureProcess.Piece(screen: page, rect: whole, scale: 2), began = ContinuousClock.now
                let answer = await controller.copyText(of: .piece(piece), screen: screen)
                check(answer?.lines == 2 && controller.pasteboard.string(forType: .string) == said, String(format: "yazı panoya geçiyor (%.0f ms)", began.duration(to: .now).milliseconds))
                let ready = TextProcess.prepare(clipboard: controller.pasteboard.name.rawValue)
                try? await Task.sleep(for: .seconds(3))
                controller.pasteboard.clearContents()
                let again = ContinuousClock.now
                _ = await controller.copyText(of: .piece(piece), screen: screen, with: ready)
                check(controller.pasteboard.string(forType: .string) == said, String(format: "seçim sırasında hazırlanan okuyucu da okuyor (%.0f ms)", again.duration(to: .now).milliseconds))
                // Several times: ending crashed once in eight.
                var codes: [Int32] = []
                for _ in 0..<12 {
                    let left = TextProcess.prepare(clipboard: controller.pasteboard.name.rawValue)
                    left?.giveUp()
                    codes.append(await left?.finish(nil, limit: 30).code ?? -2)
                }
                check(codes.allSatisfy { $0 == 4 }, "vazgeçilen okuyucu kendiliğinden bitiyor (12 kez\(codes.allSatisfy { $0 == 4 } ? "" : ": \(codes)"))")
                let file = folder.appendingPathComponent("yazi.png")
                if let image = page.crop(whole) { _ = PNG.write(image, scale: 2, to: file) }
                controller.pasteboard.clearContents()
                _ = await controller.copyText(of: .file(file), screen: screen)
                check(controller.pasteboard.string(forType: .string) == said, "dosyadaki yazı da panoya geçiyor")
                // Copied while the reading went on: the newer one stays.
                controller.pasteboard.clearContents()
                let slow = Task { @MainActor in await controller.copyText(of: .file(file), screen: screen) }
                try? await Task.sleep(for: .milliseconds(30))
                controller.pasteboard.clearContents()
                controller.pasteboard.setString("yeni", forType: .string)
                let late = await slow.value
                check(late?.isLate == true && controller.pasteboard.string(forType: .string) == "yeni", "geç biten okuma yeni kopyayı ezmiyor")
                controller.pasteboard.clearContents()
                controller.pasteboard.setString(said, forType: .string)
                let nothing = await controller.copyText(of: .piece(.init(screen: frozen, rect: rect, scale: 2)), screen: screen)
                check(nothing?.lines == 0 && controller.pasteboard.string(forType: .string) == said, "yazı yoksa pano değişmiyor")
                check(uses == [.capture, .capture, .copy], "sayaç: ekrandan yazı bir çekim, resimdeki yazı bir kopyalama; geç kalan ve boş çıkan sayılmıyor (\(uses.map(\.rawValue)))")
            } else { check(false, "yazılı sayfa çizilemedi") }
            // A helper that dies at once, with a picture far larger than a pipe holds: nothing may hang or be lost.
            HelperProcess.executable = { URL(fileURLWithPath: "/usr/bin/false") }
            controller.pasteboard.clearContents()
            let began = ContinuousClock.now
            await controller.deliver(frozen, nil, scale: 2, copies: true, saves: true, screen: screen, origin: nil)
            check(files().count == 2 && pasted(controller)?.pixelsWide == 600, String(format: "yardımcı süreç ölünce de kopyalıyor ve kaydediyor (%.1f sn)", began.duration(to: .now).milliseconds / 1000))
            HelperProcess.executable = { Bundle.main.executableURL }
            // A folder that can't be written to.
            saves = URL(fileURLWithPath: "/System/Kesit")
            var told: [String] = []
            controller.onFailure = { told.append($0) }
            uses = []
            await waitingChecks(controller, frozen, rect, screen) { saves = folder.appendingPathComponent("kayit-sonra", isDirectory: true) }
            check(told.isEmpty && uses.filter { $0 == .capture }.count == 8, "bekleyen çekimler: uyarı penceresi yok, sayaç her çekimi bir kez sayıyor (\(told), \(uses.count))")
            await troubleChecks(controller, frozen, rect, screen, folder)
            await roomChecks(controller)
            uses = []
            await videoChecks(controller, folder)
            check(!uses.isEmpty && uses.allSatisfy { $0 == .record }, "sayaç: videolar kayıt sayılıyor (\(uses.count))")
            uses = []
            await recoveryChecks(controller, folder)
            check(uses == [.record, .record], "sayaç: kurtarılan video ve tanıtım kaydı bir kez sayılıyor (\(uses.map(\.rawValue)))")
            controller.onFailure = nil
            controller.onDelivered = nil
            drawingChecks()
            // The menu bar icon.
            try? await Task.sleep(for: .seconds(1.5))
            // A full menu bar puts it under the notch, on a Mac that has one; that is no fault of this build.
            print(menu.screenHidingIcon == nil && menu.clickablePlace != nil ? "tamam  menü simgesi görünür yerde" : "not    menü simgesi çentiğin altında")
            // A window that isn't on screen has the number -1; this crashed once.
            try? await controller.engine.limit(to: [NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)])
            check(controller.engine.testWindows?.isEmpty == true, "ekranda olmayan pencere çökertmiyor")
            // The selection's windows wait and are used again: nothing of one selection may be seen in the next.
            let fresh = SelectionView(size: CGSize(width: 300, height: 200), scale: 2, frozen: frozen, hint: L.hintSave)
            let used = SelectionView(size: CGSize(width: 300, height: 200), scale: 2)
            used.begin(frozen: madeUpScreen(width: 600, height: 400), hint: L.hintCopy)
            used.clickTakesAll = true
            used.showSelection(CGRect(x: 40, y: 50, width: 120, height: 70))
            let marked = Snapshots.drawn(used)?.tiffRepresentation
            used.letGo()
            check(used.pictureForPreview == nil && !used.clickTakesAll && used.selectsArea && used.onSelect == nil, "kullanılan seçim penceresi görüntüyü bırakıyor")
            used.begin(frozen: frozen, hint: L.hintSave)
            let again = Snapshots.drawn(used)?.tiffRepresentation
            check(again != nil && again == Snapshots.drawn(fresh)?.tiffRepresentation && again != marked, "yeniden kullanılan seçim penceresi yenisiyle aynı görünüyor")
            // Two drags one after the other in the same view, in a window that never shows; the second starts elsewhere.
            let hidden = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: .borderless, backing: .buffered, defer: true)
            hidden.isReleasedWhenClosed = false
            hidden.contentView = used
            @MainActor func drag(_ from: CGPoint, _ to: CGPoint) -> CGRect? {
                var chosen: CGRect?
                used.onSelect = { chosen = $0 }
                func event(_ type: NSEvent.EventType, _ at: CGPoint) -> NSEvent? {
                    NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: 0, windowNumber: hidden.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                }
                if let down = event(.leftMouseDown, from), let move = event(.leftMouseDragged, to), let up = event(.leftMouseUp, to) {
                    used.mouseDown(with: down)
                    used.mouseDragged(with: move)
                    used.mouseUp(with: up)
                }
                return chosen
            }
            check(drag(CGPoint(x: 20, y: 30), CGPoint(x: 120, y: 90)) == CGRect(x: 20, y: 30, width: 100, height: 60), "hazır pencerede ilk sürükleme")
            used.letGo()
            used.begin(frozen: frozen, hint: L.hintCopy)
            check(drag(CGPoint(x: 200, y: 150), CGPoint(x: 150, y: 100)) == CGRect(x: 150, y: 100, width: 50, height: 50), "aynı pencerede ikinci sürükleme kendi yerinden başlıyor")
            hidden.contentView = nil
            Memory.releaseSoon()
            try? await Task.sleep(for: .seconds(2))
            let without = Double(Memory.footprint) / 1_048_576
            SelectionOverlay.makeReady()
            try? await Task.sleep(for: .seconds(1))
            print(String(format: "not    hazır bekleyen seçim pencereleri: %.1f MB", Double(Memory.footprint) / 1_048_576 - without))
            check(SelectionOverlay.readyCount == NSScreen.screens.count, "her ekran için bir seçim penceresi hazır (\(SelectionOverlay.readyCount))")
            Memory.releaseSoon()
            try? await Task.sleep(for: .seconds(2))
            print(String(format: "not    bütün bunlardan sonra bellek %.1f MB", Double(Memory.footprint) / 1_048_576))
            // Last: its controls live in a process of their own otherwise, and would count here.
            settingsChecks()
            AccessChecks.run()
            AppSettings.usage.finish()
            check((try? Data(contentsOf: AppSettings.usage.url)) == counted, "sınama kullanıcının kullanım sayısına karışmıyor")
            controller.pasteboard.releaseGlobally()
            print(failures == 0 ? "GECTI" : "KALDI \(failures)")
            fflush(stdout)
            exit(failures == 0 ? 0 : 1)
        }
    }

    /// What the next launch does with recordings that a crash cut off: a video that opens, one whose end is missing, one that
    /// was only being finished, one that is gone, and a film.
    private static func recoveryChecks(_ controller: CaptureController, _ folder: URL) async {
        let place = folder.appendingPathComponent("yarim", isDirectory: true), manager = FileManager.default
        try? manager.createDirectory(at: place, withIntermediateDirectories: true)
        let whole = place.appendingPathComponent("acilan.mp4"), broken = place.appendingPathComponent("sonu-yok.mp4"), known = place.appendingPathComponent("listede.mp4"), film = place.appendingPathComponent("film.kesitfilm")
        guard await HelperProcess.run(["-YapayVideo", "yok", whole.path])?.code == 0, let bytes = try? Data(contentsOf: whole) else { return check(false, "yapay video yazılamadı") }
        try? bytes.prefix(bytes.count / 2).write(to: broken)
        try? bytes.write(to: known)
        try? manager.createDirectory(at: film, withIntermediateDirectories: true)
        try? bytes.write(to: FilmProcess.video(of: film))
        controller.recents.keep(Capture(kind: .video, saved: known))
        let left = [whole, broken, known, place.appendingPathComponent("yok.mp4"), film].map { AppSettings.Recording(file: $0, sound: "off") }
        // Through the mark, as one Kesit leaves it to the next.
        let mark = AppSettings.recordingMark
        AppSettings.recordingMark = place.appendingPathComponent("isaret/kayitta")
        controller.marksRecordings = true
        AppSettings.markRecording(left)
        // What the next Kesit would find if this one ended while it looked at each of them.
        var found: [Bool] = [], onMark: [Int] = [], halfway: [AppSettings.Recording] = []
        controller.onRecovered = {
            found.append($1)
            let still = AppSettings.interrupted()
            onMark.append(still.count)
            if $0.file == known { halfway = still }
        }
        controller.takeOver(AppSettings.interrupted())
        await controller.recover()
        check(found == [true, false, true, false, true], "yarıda kalan kayıtların hangisi açılıyor, doğru bulunuyor (\(found))")
        check(onMark == [5, 4, 3, 2, 1] && !manager.fileExists(atPath: AppSettings.recordingMark.path), "kayıt, kurtarılması bitince işaretten siliniyor (\(onMark))")
        check(halfway.map(\.file) == left.suffix(3).map(\.file) && halfway.allSatisfy { $0.tries == 1 }, "kurtarma yarıda kesilirse kalanlar sonraki açılışa kalıyor")
        // One that ended three Kesits is said to be lost, not opened a fourth time.
        found = []
        AppSettings.markRecording([.init(file: whole, sound: "off", tries: CaptureController.mostTries)])
        controller.takeOver(AppSettings.interrupted())
        await controller.recover()
        check(found == [false] && !manager.fileExists(atPath: AppSettings.recordingMark.path), "üç açılışta kurtarılamayan kayıt bir daha denenmiyor")
        // An empty mark says that something was recorded but not what.
        manager.createFile(atPath: AppSettings.recordingMark.path, contents: nil)
        controller.takeOver(AppSettings.interrupted())
        check(!manager.fileExists(atPath: AppSettings.recordingMark.path), "okunamayan işaret siliniyor")
        controller.marksRecordings = false
        AppSettings.recordingMark = mark
        controller.onRecovered = nil
        let videos = controller.recents.list().compactMap(\.saved?.lastPathComponent)
        check(videos.contains("acilan.mp4") && !videos.contains("sonu-yok.mp4") && videos.filter { $0 == "listede.mp4" }.count == 1, "açılan video son çekimlere giriyor, açılmayan girmiyor")
        check((try? Data(contentsOf: broken)) == bytes.prefix(bytes.count / 2), "açılmayan dosyaya dokunulmuyor")
    }

    /// Two captures the person's folder doesn't take, then six that are only copied, then a folder that can be written to.
    private static func waitingChecks(_ controller: CaptureController, _ frozen: FrozenScreen, _ rect: CGRect, _ screen: NSScreen, repair: () -> Void) async {
        let waiting = controller.waiting, recents = controller.recents
        var said: [(result: CaptureResult, note: String?)] = []
        let delivered = controller.onDelivered
        controller.onDelivered = { said.append(($0, $1)) }
        await controller.deliver(frozen, rect, scale: 2, copies: false, saves: true, screen: screen, origin: nil)
        await controller.deliver(frozen, rect, scale: 2, copies: true, saves: true, screen: screen, origin: nil)
        check(said.map(\.result) == [.kept, .copied] && said.map(\.note) == [L.waitsNote, nil], "yazılamayan klasör bir kez, kısa bir satırla söyleniyor")
        for _ in 0..<6 { await controller.deliver(frozen, rect, scale: 2, copies: true, saves: false, screen: screen, origin: nil) }
        recents.sweep()
        let tried = await waiting.tryNow()
        check(tried == 0 && waiting.count == 2 && waiting.isWatching && recents.list().filter(recents.waits).count == 2, "altı yeni çekimden sonra da ikisi duruyor, Kesit denemeyi sürdürüyor")
        repair()
        let saved = await waiting.tryNow(), folder = controller.folder()
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        check(saved == 2 && files.count == 2 && files.allSatisfy { isRight((try? Data(contentsOf: $0)).flatMap(NSBitmapImageRep.init(data:)), rect) }, "klasör yazılabilir olunca ikisi de kendiliğinden kaydediliyor, pikseller birebir")
        check(waiting.count == 0 && !waiting.isWatching && !recents.list().contains(where: recents.waits), "bekleyen kalmayınca deneme bitiyor")
        controller.onDelivered = delivered
    }

    /// A disk that is nearly full, made up: nothing is recorded here.
    private static func roomChecks(_ controller: CaptureController) async {
        var said: [String] = []
        let failure = controller.onFailure, disk = controller.diskSpace
        controller.onFailure = { said.append($0) }
        controller.diskSpace = { _ in DiskSpace(usable: 1_500_000_000, free: 1_200_000_000) }
        let little = await controller.hasRoom()
        controller.diskSpace = { _ in nil }
        let silent = await controller.hasRoom()
        controller.diskSpace = disk
        let real = DiskSpace(at: controller.folder()), enough = await controller.hasRoom()
        check(!little && said == [L.noRoom], "diskte yer azken kayıt başlamıyor ve söyleniyor: \(L.noRoomDetail(1_200_000_000))")
        check(silent && real != nil && enough == real?.isEnoughToBegin, "yanıt vermeyen disk kaydı engellemiyor, gerçek disk soruluyor (\((real?.free ?? 0) / 1_000_000_000) GB boş)")
        controller.onFailure = failure
    }

    /// What went wrong once and was announced as if it had worked.
    private static func troubleChecks(_ controller: CaptureController, _ frozen: FrozenScreen, _ rect: CGRect, _ screen: NSScreen, _ folder: URL) async {
        var said: [String] = []
        controller.onFailure = { said.append($0) }
        func wait(_ done: () -> Bool) async { for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(50)) } }
        // One of the last captures whose file went while the menu was open.
        for kind in [Capture.Kind.image, .video] {
            controller.pasteboard.clearContents()
            controller.pasteboard.setString("eski", forType: .string)
            said = []
            controller.copyAgain(Capture(kind: kind, saved: folder.appendingPathComponent("tasindi.\(kind == .image ? "png" : "mp4")")))
            await wait { !said.isEmpty }
            check(said == [L.copyFailed] && controller.pasteboard.string(forType: .string) == "eski", "dosyası giden \(kind == .image ? "çekim" : "video"): söyleniyor, pano değişmiyor")
        }
        // No file can be written at all, as on a full disk: copying still works.
        let recents = controller.recents
        controller.recents = RecentCaptures(folder: URL(fileURLWithPath: "/System/Kesit/Son", isDirectory: true))
        controller.pasteboard.clearContents()
        said = []
        await controller.deliver(frozen, rect, scale: 2, copies: true, saves: false, screen: screen, origin: nil)
        check(isRight(pasted(controller), rect) && said == [L.onlyCopied], "diske hiç yazılamayınca da kopyalıyor ve söylüyor")
        // The same with the person's folder on a disk that has room.
        let folderBefore = controller.folder, other = folder.appendingPathComponent("baska-disk", isDirectory: true)
        var results: [CaptureResult] = []
        let delivered = controller.onDelivered
        controller.folder = { other }
        controller.onDelivered = { result, _ in results.append(result) }
        said = []
        await controller.deliver(frozen, rect, scale: 2, copies: false, saves: true, screen: screen, origin: nil)
        let saved = (try? FileManager.default.contentsOfDirectory(at: other, includingPropertiesForKeys: nil)) ?? []
        check(said.isEmpty && results == [.saved] && saved.count == 1 && isRight(saved.first.flatMap { try? Data(contentsOf: $0) }.flatMap(NSBitmapImageRep.init(data:)), rect),
              "önbelleğe yazılamayınca da klasöre kaydediyor")
        (controller.folder, controller.onDelivered) = (folderBefore, delivered)
        controller.recents = recents
        previewCheck()
        await lastWordsCheck()
        // A waiting selection window that ended up elsewhere is not used again.
        SelectionOverlay.makeReady()
        SelectionOverlay.readyPanels.first?.setFrame(CGRect(x: -900, y: -900, width: 300, height: 200), display: false)
        SelectionOverlay.makeReady()
        let places = SelectionOverlay.readyPanels.map(\.frame)
        check(places.count == NSScreen.screens.count && NSScreen.screens.allSatisfy { places.contains($0.frame) }, "yeri değişmiş hazır pencerenin yerine yenisi yapılıyor")
    }

    /// Processes that say one line and end at once: the line has to come first, each time.
    private static func lastWordsCheck() async {
        var inOrder = 0, ended = 0
        for _ in 0..<80 {
            var line = ""
            let process = WindowProcess(["-c", "echo bitti; exit 7"], program: URL(fileURLWithPath: "/bin/sh"), onLine: { line = $0 }, onEnd: { _, code in
                ended += 1
                if line == "bitti", code == 7 { inOrder += 1 }
            })
            let before = ended
            for _ in 0..<400 where ended == before { try? await Task.sleep(for: .milliseconds(5)) }
            withExtendedLifetime(process) {}
        }
        check(inOrder == 80, "biten sürecin son satırı bitişinden önce geliyor (80'de \(inOrder))")
    }

    /// A card that comes up under the pointer hears of its movement, not of its coming.
    private static func previewCheck() {
        let card = PreviewView(content: .init(title: "a", detail: "b"))
        var heard: [Bool] = []
        card.onHover = { heard.append($0) }
        guard let move = NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) else { return }
        card.mouseMoved(with: move)
        card.mouseMoved(with: move)
        card.mouseExited(with: move)
        card.mouseEntered(with: move)
        check(heard == [true, false, true], "imlecin altında çıkan önizleme ilk kımıldayışta üstünde sayıyor")
    }

    /// Recorded videos on their way from ScreenCaptureKit's file to the preview: made up as it leaves them, with a voice that
    /// macOS writes into a file. Nothing is recorded and nothing is heard.
    private static func videoChecks(_ controller: CaptureController, _ folder: URL) async {
        var said: [String] = [], report: VideoFinisher.Report?, isSilent = false
        controller.onFailure = { said.append($0) }
        controller.onVideo = { (report, isSilent) = ($0, $1) }
        /// Two and a half seconds of a changing screen, then stillness; stopped when the sound ends. Made in another process:
        /// the encoders' memory is not Kesit's.
        func video(_ name: String, _ sound: AppSettings.Sound, _ kind: String, length: Double) async -> URL {
            let file = folder.appendingPathComponent(name + ".mp4")
            check(await HelperProcess.run(["-YapayVideo", kind, file.path])?.code == 0, "\(name): yapay video hazır")
            try? FileManager.default.copyItem(at: file, to: folder.appendingPathComponent(name + "-once.mp4"))
            if name == "yardimci" { HelperProcess.executable = { URL(fileURLWithPath: "/usr/bin/false") } }
            (report, isSilent) = (nil, false)
            await controller.recordingEnded(.init(file: file, sound: sound, length: length), cutShort: false)
            return file
        }
        func text(_ value: Double?) -> String { value.map { String(format: "%.1f", $0) } ?? "yok" }

        let file = await video("mikrofon", .microphone, "konusma", length: 1), ends = await lengths(file)
        check(report.map { abs(($0.loudnessAfter ?? 0) + 16) < 0.5 && ($0.peakAfter ?? 0) <= -1 && $0.hasVoice == true } == true,
              "mikrofon: \(text(report?.loudnessBefore)) LUFS, sonra \(text(report?.loudnessAfter)) LUFS, tepe \(text(report?.peakAfter)) dBTP")
        check(ends.map { abs($0.pictures - $0.sound) < 0.002 } == true, String(format: "görüntü sesle birlikte bitiyor: önce %.2f, sonra %.2f sn; ses %.2f sn", report?.recordedPictures ?? 0, ends?.pictures ?? 0, ends?.sound ?? 0))
        check(controller.recents.list().first?.saved == file && !isSilent, "video son çekimlerde")
        _ = await video("gurultu", .microphone, "-61", length: 5)
        check(report.map { $0.hasVoice == false && ($0.loudnessAfter ?? $0.loudnessBefore ?? 0) < -45 } == true, "yalnız gürültü: \(text(report?.loudnessBefore)) LUFS, sonra \(text(report?.loudnessAfter)) LUFS")
        _ = await video("sistem", .system, "-30", length: 5)
        check(report.map { $0.boost == nil && $0.pictures == $0.sound } == true && !isSilent, "sistem sesine dokunulmuyor, görüntü uzuyor")
        _ = await video("sistem-sessiz", .system, "sessiz", length: 5)
        check(isSilent, "baştan sona sessiz sistem sesi önizlemede söyleniyor")
        let still = await video("sessiz", .off, "yok", length: 6), end = await lengths(still)?.pictures
        check(end.map { abs($0 - 6) < 0.01 } == true && !isSilent, String(format: "sesi kapalı video durdurulana kadar sürüyor: %.2f sn", end ?? 0))
        // The helper dies: the video stays as macOS recorded it and is still delivered.
        let raw = await video("yardimci", .microphone, "-50", length: 3)
        HelperProcess.executable = { Bundle.main.executableURL }
        let before = try? Data(contentsOf: folder.appendingPathComponent("yardimci-once.mp4"))
        check(report == nil && before != nil && before == (try? Data(contentsOf: raw)) && controller.recents.list().first?.saved == raw, "bitirme süreci ölünce video olduğu gibi kalıyor")
        check(said.isEmpty, "videolarda uyarı yok\(said.isEmpty ? "" : ": \(said)")")
        controller.onVideo = nil
    }

    /// The helper's side: writes one made-up video. `konusma`: speech as quiet as a laptop's microphone records it (-41.6 LUFS)
    /// over the hiss of a room (-61 dB); a number: a hiss that loud; `sessiz`: a sound track without a sound; `yok`: none.
    static func makeVideoIfAsked(_ arguments: [String]) {
        guard arguments.count == 4, arguments[1] == "-YapayVideo" else { return }
        let kind = arguments[2], file = URL(fileURLWithPath: arguments[3])
        Task.detached {
            var samples: [Float]?
            switch kind {
            case "konusma":
                guard let voice = await speech(file.deletingLastPathComponent(), loudness: -41.6) else { HelperProcess.end(3) }
                samples = MadeUpVideo.sum(voice, MadeUpVideo.hiss(Double(voice.count) / MadeUpVideo.rate, decibels: -61))
            case "sessiz": samples = [Float](repeating: 0, count: 240_000)
            case "yok": break
            default: samples = MadeUpVideo.hiss(5, decibels: Double(kind) ?? -60)
            }
            do { try await MadeUpVideo.write(file, pictures: 2.65, sound: samples) } catch { HelperProcess.end(4) }
            HelperProcess.end(0)
        }
        dispatchMain()
    }

    private static func lengths(_ file: URL) async -> (pictures: Double, sound: Double)? {
        let asset = AVURLAsset(url: file)
        guard let tracks = try? await asset.load(.tracks), let picture = tracks.first(where: { $0.mediaType == .video }), let end = try? await picture.load(.timeRange).end.seconds else { return nil }
        guard let sound = tracks.first(where: { $0.mediaType == .audio }) else { return (end, 0) }
        return (end, (try? await sound.load(.timeRange).end.seconds) ?? 0)
    }

    /// A few Turkish sentences by macOS's own voice, written to a file and never played, brought to a loudness.
    private nonisolated static func speech(_ folder: URL, loudness: Double) async -> [Float]? {
        let file = folder.appendingPathComponent("konusma.wav")
        // The Turkish voice, or on a Mac without it the one that is there.
        for (voice, words) in [(["-v", "Yelda"], "Şimdi bu ekranda ne yaptığımı anlatıyorum. [[slnc 900]] Önce menüyü açıyorum, sonra alanı seçiyorum. [[slnc 700]] İşte bu kadar."),
                               ([], "Now I explain what I do on this screen. [[slnc 900]] First I open the menu, then I choose the area. [[slnc 700]] That is all.")] {
            let say = Process()
            say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            say.arguments = voice + ["-o", file.path, "--data-format=LEF32@48000", words]
            say.standardError = FileHandle.nullDevice
            guard (try? say.run()) != nil else { return nil }
            while say.isRunning { try? await Task.sleep(for: .milliseconds(50)) }
            if say.terminationStatus == 0 { break }
        }
        guard let sound = try? AVAudioFile(forReading: file), let buffer = AVAudioPCMBuffer(pcmFormat: sound.processingFormat, frameCapacity: AVAudioFrameCount(sound.length)),
              (try? sound.read(into: buffer)) != nil, let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return nil }
        let mono = Array(UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength)))
        var survey = SoundSurvey(channels: 2)
        mono.flatMap { [$0, $0] }.withUnsafeBufferPointer { survey.add($0) }
        survey.finish()
        guard let now = survey.loudness else { return nil }
        let gain = Float(pow(10, (loudness - now) / 20))
        return mono.map { $0 * gain }
    }

    /// The Settings window's kind and its ways out, without showing it.
    private static func settingsChecks() {
        let settings = SettingsWindow()
        var closed = 0
        settings.onClose = { closed += 1 }
        let window = settings.make()
        check(!window.styleMask.contains(.nonactivatingPanel) && !(window is NSPanel) && !window.hidesOnDeactivate && window.level == .normal && window.canBecomeKey,
              "Ayarlar düz bir pencere: tıklanınca öne gelir ve önde kalır")
        check(window.standardWindowButton(.closeButton)?.isEnabled == true, "Ayarlar'ın kapatma düğmesi açık")
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13)
        NSApp.mainMenu?.items.first?.submenu?.items.first?.target = window
        check(key.map { window.performKeyEquivalent(with: $0) } == true && closed == 1, "⌘W Ayarlar'ı kapatıyor")
        _ = settings.make()
        settings.close()
        check(closed == 2, "kapatma düğmesi Ayarlar'ı kapatıyor")
        // How long the preview stays: as chosen, at least nine seconds with a note, and half a minute for VoiceOver.
        func stays(_ seconds: Int, note: Bool = false, listens: Bool = false) -> TimeInterval { PreviewPanel.duration(hasNote: note, seconds: seconds, isNeeded: listens) }
        check([stays(3), stays(10), stays(3, note: true), stays(30, note: true), stays(3, listens: true), Patience.time(12, isNeeded: true)] == [3, 10, 9, 30, 30, 30], "önizleme seçilen süre kadar kalıyor, VoiceOver açıkken en az yarım dakika")
        func popups(_ view: NSView) -> [NSPopUpButton] { ((view as? NSPopUpButton).map { [$0] } ?? []) + view.subviews.flatMap(popups) }
        check(popups(SettingsView()).map { $0.accessibilityLabel() ?? "" } == [L.fullAndWindow, L.previewStays, L.videoSound], "Ayarlar'ın seçimleri VoiceOver'da adlarıyla okunuyor")
        // The first launch: nothing is ticked for a new person, and the keys another app has are named. It isn't closed here:
        // that would decide for whoever uses this Mac.
        let clashes = HotKeys.shared.clashes
        HotKeys.shared.clashes = [.areaCopy: .otherApp]
        let welcome = WelcomeView()
        func texts(_ view: NSView) -> [String] { ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap(texts) }
        func boxes(_ view: NSView) -> [NSButton] { ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(boxes) }
        let login = boxes(welcome).first { $0.title == L.welcomeLogin }, taken = HotKeys.shared.shortcut(for: .areaCopy).map(HotKeys.display) ?? ""
        check(login?.state == .off, "ilk açılışta girişte açılma işaretli gelmiyor")
        check(texts(welcome).contains(L.welcomeClash(taken)), "ilk açılışta başka uygulamanın tuşu söyleniyor")
        HotKeys.shared.clashes = clashes
        NSApp.mainMenu = nil
    }

    /// The drawing's keys and pointer, in a window that never shows.
    private static func drawingChecks() {
        guard let picture = Snapshots.desktop(size: CGSize(width: 400, height: 260), scale: 1) as CGImage? else { return }
        let view = EditorView(size: CGSize(width: 800, height: 600), image: picture, scale: 1, origin: CGPoint(x: 200, y: 200)), canvas = view.canvas
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        var ended: [Editor.Ending] = []
        view.onEnd = { ended.append($0) }
        /// `at`: in the picture's points from its top left.
        func pointer(_ type: NSEvent.EventType, _ at: CGPoint) {
            guard let event = NSEvent.mouseEvent(with: type, location: canvas.convert(at, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                                 context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            switch type {
            case .leftMouseDown: canvas.mouseDown(with: event)
            case .leftMouseDragged: canvas.mouseDragged(with: event)
            default: canvas.mouseUp(with: event)
            }
        }
        func key(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = [], repeats: Bool = false) {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                               characters: text, charactersIgnoringModifiers: text, isARepeat: repeats, keyCode: code) else { return }
            if flags.isEmpty { view.keyDown(with: event) } else { _ = view.performKeyEquivalent(with: event) }
        }
        let clear = canvas.flattened()?.dataProvider?.data as Data?
        canvas.tool = .box
        pointer(.leftMouseDown, CGPoint(x: 20, y: 20))
        pointer(.leftMouseDragged, CGPoint(x: 90, y: 70))
        pointer(.leftMouseUp, CGPoint(x: 90, y: 70))
        canvas.tool = .blur
        pointer(.leftMouseDown, CGPoint(x: 40, y: 100))
        pointer(.leftMouseDragged, CGPoint(x: 300, y: 200))
        key(6, "z", .command)
        pointer(.leftMouseDragged, CGPoint(x: 310, y: 210))
        pointer(.leftMouseUp, CGPoint(x: 310, y: 210))
        check(canvas.markCount == 1, "sürüklerken ⌘Z çizileni bırakıyor, önceki işarete dokunmuyor")
        canvas.undo()
        check(canvas.markCount == 0 && canvas.flattened()?.dataProvider?.data as Data? == clear, "geri alınca resim ilk hali")
        pointer(.leftMouseDown, CGPoint(x: 40, y: 100))
        pointer(.leftMouseDragged, CGPoint(x: 300, y: 200))
        canvas.finishMark()
        check(canvas.markCount == 1 && canvas.flattened()?.dataProvider?.data as Data? != clear, "bırakılmadan bitirilen bulanıklaştırma resimde")
        key(53, "\u{1B}", repeats: true)
        key(36, "\r", repeats: true)
        check(ended.isEmpty, "basılı kalan ⎋ ve ↩ çizimi kapatmıyor")
        key(53, "\u{1B}")
        check(ended == [.cancel], "⎋ çizimi kapatıyor")
        // A text dropped with ⎋, then ⌘Z in the next one: it once reached for the text that was gone.
        canvas.tool = .text
        pointer(.leftMouseDown, CGPoint(x: 100, y: 100))
        let writer = canvas.subviews.compactMap { $0 as? NSTextView }.last
        writer?.insertText("abc", replacementRange: NSRange(location: NSNotFound, length: 0))
        writer?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        pointer(.leftMouseDown, CGPoint(x: 120, y: 5))
        key(6, "z", .command)
        let next = canvas.subviews.compactMap { $0 as? NSTextView }.last
        check(canvas.isWriting && next !== writer && next?.frame.minY == 0, "yeni yazıda ⌘Z eskisine uzanmıyor; kenardaki yazı resmin içinde başlıyor")
        next?.insertText("Bu düğme yanlış yerde duruyor, daha yukarıda olmalı", replacementRange: NSRange(location: NSNotFound, length: 0))
        canvas.commitText()
        check(canvas.markCount == 2, "yazı işaret oluyor")
        window.contentView = nil
    }

    static func check(_ ok: Bool, _ what: String) {
        if !ok { failures += 1 }
        print((ok ? "tamam  " : "HATA   ") + what)
        fflush(stdout)
    }

    /// Every pixel tells where it is.
    private static func madeUpScreen(width: Int, height: Int) -> FrozenScreen? {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        guard let buffer = made, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess, let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        for y in 0..<height {
            let row = (base + y * CVPixelBufferGetBytesPerRow(buffer)).assumingMemoryBound(to: UInt8.self)
            for x in 0..<width { row[x * 4] = UInt8(x % 251); row[x * 4 + 1] = UInt8(y % 241); row[x * 4 + 2] = UInt8((x + y) % 239); row[x * 4 + 3] = 255 }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return FrozenScreen(buffer: buffer)
    }

    /// Black words on white.
    private static func page(_ text: String, width: Int, height: Int) -> FrozenScreen? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: FrozenScreen.space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        (text as NSString).draw(in: CGRect(x: 30, y: 20, width: width - 60, height: height - 50), withAttributes: [.font: NSFont.systemFont(ofSize: 30), .foregroundColor: NSColor.black])
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage().flatMap(Snapshots.frozen)
    }

    private static func pasted(_ controller: CaptureController) -> NSBitmapImageRep? { controller.pasteboard.data(forType: .png).flatMap(NSBitmapImageRep.init(data:)) }

    private static func isRight(_ rep: NSBitmapImageRep?, _ rect: CGRect) -> Bool {
        guard let rep, rep.pixelsWide == Int(rect.width), rep.pixelsHigh == Int(rect.height), rep.size == CGSize(width: rect.width / 2, height: rect.height / 2) else { return false }
        var values = [Int](repeating: 0, count: 4)
        for (x, y) in [(0, 0), (1, 0), (0, 1), (150, 77), (Int(rect.width) - 1, Int(rect.height) - 1)] {
            rep.getPixel(&values, atX: x, y: y)
            let sx = x + Int(rect.minX), sy = y + Int(rect.minY)
            if values[0] != (sx + sy) % 239 || values[1] != sy % 241 || values[2] != sx % 251 { return false }
        }
        return true
    }
}
