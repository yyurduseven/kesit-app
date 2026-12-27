import Foundation
import KesitCore
import KesitWords

/// The English and the Turkish of one text; which one is shown is KesitWords' matter.
private func w(_ english: String, _ turkish: String) -> String { Words.text(english, turkish) }

/// Every text the person sees, in one place.
enum L {
    static let appName = "Kesit"

    // Menu
    static let areaCopy = w("Copy Area", "Alan Seç ve Kopyala")
    static let areaSave = w("Save Area", "Alan Seç ve Kaydet")
    static let fullScreen = w("Capture Full Screen", "Tam Ekran")
    static let window = w("Capture Window", "Pencere")
    static let videoArea = w("Record Area", "Video Kaydet: Alan")
    static let videoFull = w("Record Full Screen", "Video Kaydet: Tam Ekran")
    static let text = w("Copy Text", "Yazıyı Kopyala")
    static let film = w("Record Demo Video…", "Tanıtım Videosu…")
    /// What the files of demo videos begin with.
    static let filmFile = w("Kesit Demo", "Kesit Tanıtım")
    static let recents = w("Recent Captures: click to copy", "Son Çekimler: tıkla kopyala")
    static let noRecents = w("No Recent Captures", "Son Çekimler: henüz yok")
    static let drawOnLast = w("Draw on Last Capture", "Son Çekimin Üstüne Çiz")
    static let openLastVideo = w("Open Last Video", "Son Videoyu Aç")
    static let openFolder = w("Open Folder", "Klasörü Aç")
    static let settings = w("Settings…", "Ayarlar…")
    static let quit = w("Quit Kesit", "Kesit'ten Çık")
    static let needsPermission = w("Allow Screen Recording…", "Ekran Kaydı İznini Ver…")
    static func shortcutsTaken(_ list: String) -> String { w("In use by another app: \(list)", "Kısayol başka uygulamada: \(list)") }

    // Selecting
    static let hintCopy = w("Drag to copy", "Kopyalamak için sürükle")
    static let hintSave = w("Drag to save", "Kaydetmek için sürükle")
    static let hintVideo = w("Drag over the area to record", "Kaydedilecek alanı sürükle")
    static let hintText = w("Drag over text to copy it", "Yazısını kopyalamak için sürükle")
    static let hintFilm = w("Demo video: drag over an area, or click for the full screen", "Tanıtım videosu: alanı sürükle, bütün ekran için tıkla")
    static let hintWindow = w("Click a window", "Pencereye tıkla")
    static func pixels(_ width: Int, _ height: Int) -> String { "\(width) × \(height)" }

    // The magnifier, and an area that stays open
    /// Pixels from the left and from the top.
    static func place(_ x: Int, _ y: Int) -> String { "X \(x)  Y \(y)" }
    static func edge(_ edge: Aim.Edge) -> String {
        switch edge {
        case .left: w("Left edge", "Sol kenar")
        case .right: w("Right edge", "Sağ kenar")
        case .top: w("Top edge", "Üst kenar")
        case .bottom: w("Bottom edge", "Alt kenar")
        }
    }
    static let releaseToAdjust = w("Release with ⇧ to adjust", "⇧ ile bırak: ince ayar")
    static let adjust = w("Arrow keys: adjust · Space: other corner · ↩: done", "Ok tuşları: ayarla · Boşluk: öteki köşe · ↩: tamam")
    static let staysOpen = w("The area stays open. The arrow keys move its edges by one pixel, Space takes the other corner, Return finishes",
                             "Alan açık duruyor. Ok tuşları kenarını birer piksel taşır, boşluk tuşu öteki köşeyi ele alır, Return bitirir")

    // Selecting with the keys: beside the crosshair, and what VoiceOver says
    static func aim(orAll: Bool) -> String {
        orAll ? w("Space: first corner · ↩: full screen", "Boşluk: ilk köşe · ↩: bütün ekran") : w("Space: first corner", "Boşluk: ilk köşe")
    }
    static let grow = w("Arrow keys: make it larger", "Ok tuşları: alanı büyüt")
    /// ↩ takes what stands before it: a size, or a window.
    static func takes(_ what: String) -> String { "\(what) · ↩" }
    static func aimSpoken(orAll: Bool) -> String {
        w("Or move the crosshair with the arrow keys, farther with Shift or Option. Space sets the first corner, Return finishes" + (orAll ? ", or takes the full screen without a corner." : "."),
          "Ya da artı işaretini ok tuşlarıyla taşı; Shift ya da Option ile daha uzağa gider. Boşluk tuşu ilk köşeyi koyar, Return bitirir" + (orAll ? "; köşe yoksa bütün ekranı alır." : "."))
    }
    static let windowsSpoken = w("Or go through the windows with Tab and capture one with Return", "Ya da Sekme tuşuyla pencereleri gez, Return ile çek")
    static func placeSpoken(_ left: Int, _ top: Int) -> String { w("\(left) from the left, \(top) from the top", "Soldan \(left), üstten \(top)") }
    static func pixelsSpoken(_ width: Int, _ height: Int) -> String { w("\(width) by \(height) pixels", "Genişlik \(width), yükseklik \(height) piksel") }
    static let firstCorner = w("First corner set. The arrow keys make the area larger", "İlk köşe kondu. Ok tuşları alanı büyütür")
    static let otherCorner = w("The arrow keys move the other corner now", "Ok tuşları şimdi öteki köşeyi taşıyor")
    static let noArea = w("There is no area yet. Space sets the first corner, then the arrow keys make it larger", "Henüz alan yok. Boşluk tuşu ilk köşeyi koyar, ok tuşları alanı büyütür")
    static func screenSpoken(_ number: Int, of count: Int) -> String { w("Screen \(number) of \(count)", "Ekran \(number), toplam \(count)") }
    static func windowSpoken(_ name: String, _ number: Int, of count: Int) -> String { w("\(name), window \(number) of \(count)", "\(name), pencere \(number), toplam \(count)") }
    static let noWindows = w("There is no window to capture", "Çekilecek pencere yok")

    // Preview
    static let copied = w("Copied", "Kopyalandı")
    static let saved = w("Saved", "Kaydedildi")
    static let savedAndCopied = w("Saved and copied", "Kaydedildi ve kopyalandı")
    static let kept = w("Kept in Recent Captures", "Son Çekimler'de duruyor")
    static let waits = w("Waiting to be saved", "Kaydedilmeyi bekliyor")
    static let copiedAndWaits = w("Copied, waiting to be saved", "Kopyalandı, kaydı bekliyor")
    static let waitsNote = w("Couldn't save to the folder. Kesit will keep trying.", "Klasöre yazılamadı. Kesit kaydetmeyi kendisi yeniden deneyecek.")
    static func waiting(_ count: Int) -> String { w("\(Words.count(count, "capture", "captures")) waiting to be saved", "\(count) çekim kaydedilmeyi bekliyor") }
    static let stillWaits = w("Still can't save to the folder", "Klasöre hâlâ yazılamıyor")
    static func stillWaitsDetail(_ folder: String) -> String {
        w("Your captures are safe. Free up some space, or choose another folder in Settings.\n", "Çekimlerin duruyor. Diskte yer aç ya da Ayarlar'dan başka bir klasör seç.\n") + folder
    }
    static func title(_ result: CaptureResult) -> String {
        switch result {
        case .savedAndCopied: savedAndCopied
        case .saved: saved
        case .copied: copied
        case .kept: kept
        }
    }
    static let videoSaved = w("Video saved", "Video kaydedildi")
    static let finishingVideo = w("Finishing the video…", "Video hazırlanıyor…")
    static let finishingVideoDetail = w("Saved; adjusting the sound", "Kaydedildi, sesi düzenleniyor")
    static let videoSilent = w("This video has no sound. To record your voice, choose Microphone in Settings.", "Bu videoda ses yok. Konuşmanı da kaydetmek için Ayarlar'da Mikrofon'u seç.")
    static let previewDraw = w("Click to draw on it", "Çizmek için tıkla")
    static let previewOpen = w("Click to open", "Açmak için tıkla")

    // Text
    static let previewText = w("Copy text", "Yazısını kopyala")
    static let readingText = w("Reading the text…", "Yazı okunuyor…")
    static let readingTextDetail = w("This takes a second or two", "Bir iki saniye sürer")
    static let noText = w("No text found", "Yazı bulunamadı")
    static let noTextDetail = w("The clipboard is unchanged", "Pano değişmedi")
    static let textFailed = w("The text couldn't be read", "Yazı okunamadı")
    static let textLate = w("Text not copied", "Yazı kopyalanmadı")
    static let textLateDetail = w("You copied something else in the meantime", "O sırada başka bir şey kopyalandı")
    static func textCopied(lines: Int, links: Int) -> String {
        let line = Words.count(lines, "line", "lines"), link = Words.count(links, "link", "links")
        return switch (lines, links) {
        case (_, 0): w("\(line) copied", "\(lines) satır kopyalandı")
        case (0, 1): w("Link copied", "Bağlantı kopyalandı")
        case (0, _): w("\(link) copied", "\(links) bağlantı kopyalandı")
        case (_, 1): w("\(line) and a link copied", "\(lines) satır ve bağlantı kopyalandı")
        default: w("\(line), \(link) copied", "\(lines) satır, \(links) bağlantı kopyalandı")
        }
    }
    static let pasteText = w("Paste it anywhere", "İstediğin yere yapıştır")
    static let openLink = w("Click to open the link", "Bağlantıyı açmak için tıkla")

    // Drawing
    static func tool(_ tool: Tool) -> String {
        switch tool {
        case .arrow: w("Arrow", "Ok")
        case .box: w("Box", "Kutu")
        case .pen: w("Pen", "Kalem")
        case .text: w("Text", "Yazı")
        case .highlight: w("Highlight", "Vurgu")
        case .blur: w("Blur", "Bulanıklaştır")
        }
    }
    /// The bar and the picture under it, for VoiceOver.
    static let drawingTools = w("Drawing tools", "Çizim araçları")
    static let drawingPicture = w("Your capture", "Çizim yaptığın görüntü")
    static let video = "Video"

    // Drawing with the keys: the line under the bar, and what VoiceOver says
    static func place(_ tool: Tool) -> String {
        switch tool {
        case .text: w("Space: start typing", "Boşluk: yazmaya başla")
        case .pen: w("The pen needs a mouse or trackpad. 1 to 6 choose another tool.", "Kalem için fare ya da izleme dörtgeni gerekir. 1-6 başka araç seçer.")
        default: w("Space: put it in the middle", "Boşluk: ortaya yerleştir")
        }
    }
    static func hold(_ tool: Tool) -> String {
        tool == .text ? w("Arrow keys: move, ⇧ farther · ↩: done · ⎋: remove", "Ok tuşları: taşı, ⇧ ile hızlı · ↩: bitti · ⎋: sil")
            : w("Arrow keys: move, ⇧ farther · ⌥ + arrow keys: resize · ↩: done · ⎋: remove", "Ok tuşları: taşı, ⇧ ile hızlı · ⌥ + ok tuşları: boyut · ↩: bitti · ⎋: sil")
    }
    static let writing = w("↩: move it into place · ⇧↩: new line · ⎋: remove", "↩: yerine taşı · ⇧↩: yeni satır · ⎋: sil")
    static let writingSpoken = w("Type the text. Return ends it, then the arrow keys move it", "Yazıyı yaz. Return bitirir, sonra ok tuşları taşır")
    static let another = w("Space: another one · ↩: copy and close", "Boşluk: bir tane daha · ↩: kopyala ve kapat")
    static let drawingSpoken = w("Drawing on your capture. 1 to 6 choose a tool, Space puts its mark in the middle, Return copies, Escape cancels",
                                 "Görüntünün üstüne çiziyorsun. 1'den 6'ya kadar tuşlar araç seçer, boşluk tuşu seçilenden bir tane ortaya yerleştirir, Return kopyalar, Escape vazgeçer")
    static func holdSpoken(_ tool: Tool) -> String {
        tool == .text ? w("The arrow keys move it, Return finishes it, Escape removes it", "Ok tuşları taşır, Return bitirir, Escape siler")
            : w("In the middle. The arrow keys move it, with Option they resize it, Return finishes it, Escape removes it", "Ortada. Ok tuşları taşır, Option ile boyutunu değiştirir, Return bitirir, Escape siler")
    }
    static func marks(_ count: Int) -> String { w(Words.count(count, "mark", "marks"), "\(count) işaret") }
    static let markDone = w("Done", "Tamam")
    static let markRemoved = w("Removed", "Silindi")
    static let undone = w("Undone", "Geri alındı")
    static let redone = w("Redone", "Yinelendi")
    static let undo = w("Undo", "Geri Al")
    static let copy = w("Copy", "Kopyala")
    static let save = w("Save", "Kaydet")
    static let cancel = w("Cancel", "Vazgeç")

    // Recording
    static func stopRecording(_ shortcut: String?) -> String { shortcut.map { w("Stop recording (\($0))", "Kaydı durdur (\($0))") } ?? w("Stop recording", "Kaydı durdur") }
    static let recordingTitle = w("Recording", "Kayıt sürüyor")
    static func recordingDetail(_ shortcut: String?) -> String {
        shortcut.map { w("Press \($0) or click here to stop.", "Durdurmak için \($0) tuşlarına ya da buraya bas.") } ?? w("Click here to stop.", "Durdurmak için buraya bas.")
    }

    // The icon under the notch
    static let hiddenTitle = w("Kesit's icon is hidden behind the notch", "Kesit'in simgesi çentiğin altında kaldı")
    static let hiddenDetail = w("Click here to move it next to the clock. You can also hold ⌘ and drag menu bar icons yourself. The shortcuts work either way.",
                                "Buraya tıkla, saatin yanına alayım. İstersen ⌘ tuşunu basılı tutup menü çubuğundaki simgeleri kendin de sürükleyebilirsin. Kısayollar her durumda çalışır.")
    static let stillHiddenDetail = w("The menu bar is full. Hold ⌘ and drag a few icons out of it. The shortcuts work either way.",
                                     "Menü çubuğu dolu. ⌘ tuşunu basılı tutup birkaç simgeyi menü çubuğundan dışarı sürükle. Kısayollar her durumda çalışır.")

    // The first launch
    static let welcomeTitle = w("Kesit is in your menu bar", "Kesit menü çubuğunda")
    static let welcomeDetail = w("Screenshots, screen recordings, and text from your screen. Nothing you capture leaves this Mac.",
                                 "Ekran görüntüsü, ekran videosu ve ekrandaki yazı. Çektiğin hiçbir şey bu Mac'ten çıkmaz.")
    static let welcomePermission = w("Screen Recording permission", "Ekran kaydı izni")
    static let welcomePermissionWhy = w("macOS lets an app see the screen only if you allow it. Kesit looks at it only when you capture or record something.",
                                        "macOS'ta bir uygulama ekranı ancak sen izin verirsen görür. Kesit ekrana yalnız çekim yaparken ya da video kaydederken bakar.")
    static let welcomePermissionNo = w("Without it, Kesit can't capture anything. You can allow it later in System Settings → Privacy & Security → Screen & System Audio Recording.",
                                       "İzin vermezsen Kesit hiçbir şey çekemez. Sonra da verebilirsin: Sistem Ayarları → Gizlilik ve Güvenlik → Ekran ve Sistem Sesi Kaydı.")
    static let welcomePermissionAsked = w("Turn on Kesit in the list that opened. If macOS asks to quit and reopen Kesit, this window comes back afterward.",
                                          "Açılan listede Kesit'i aç. macOS, Kesit'i kapatıp yeniden açmayı isteyebilir; o zaman bu pencere geri gelir.")
    static let welcomeAllow = w("Allow…", "İzin Ver…")
    static let welcomeAllowed = w("Allowed", "İzin verildi")
    static let welcomeLogin = w("Open Kesit at login", "Mac açılınca Kesit'i başlat")
    static let welcomeLoginDetail = w("That way, the shortcuts are always ready. You can change this in Settings.", "Kısayollar böylece hep hazır olur. Ayarlar'dan değiştirebilirsin.")
    static let welcomeShortcuts = w("Shortcuts", "Kısayollar")
    static func welcomeClash(_ list: String) -> String {
        w("Another app or macOS already uses \(list). Choose other shortcuts in Settings; everything is in the menu too.",
          "\(list) başka bir uygulamada ya da macOS'ta kullanılıyor. Ayarlar'dan başka kısayol seçebilirsin; hepsi menüde de var.")
    }
    static let welcomeShortcutsDetail = w("Everything is in the menu too, and you can change the shortcuts in Settings.", "Hepsi menüde de var; kısayolları Ayarlar'dan değiştirebilirsin.")
    static let welcomeDone = w("Done", "Tamam")

    // Settings
    static let settingsTitle = w("Kesit Settings", "Kesit Ayarları")
    static let folder = w("Save to", "Kayıt klasörü")
    static let fileName = w("File name", "Dosya adı")
    static let fileNameRest = w("+ date and time", "+ tarih ve saat")
    static let close = w("Close", "Kapat")
    static let cut = w("Cut", "Kes")
    static let paste = w("Paste", "Yapıştır")
    static let selectAll = w("Select All", "Tümünü Seç")
    static let change = w("Change…", "Değiştir…")
    static let choose = w("Choose", "Seç")
    static let fullAndWindow = w("Full screen and window", "Tam ekran ve pencere")
    static let resultBoth = w("Save and copy", "Kaydet ve kopyala")
    static let resultCopy = w("Copy only", "Yalnız kopyala")
    static let resultSave = w("Save only", "Yalnız kaydet")
    static let previewStays = w("Preview stays for", "Önizleme süresi")
    static func seconds(_ count: Int) -> String { w("\(count) seconds", "\(count) saniye") }
    static let magnifier = w("Magnifier", "Büyüteç")
    static let magnifierShows = w("Show while selecting an area", "Alan seçerken göster")
    static let magnifierHelp = w("Shows the exact pixel where the area ends. Release the mouse with ⇧ held to adjust it with the arrow keys.",
                                 "Alanın tam hangi pikselde bittiğini gösterir. Fareyi ⇧ basılıyken bırakırsan alanı ok tuşlarıyla ayarlayabilirsin.")
    static let videoSound = w("Video sound", "Video sesi")
    static let soundOff = w("Off", "Kapalı")
    static let soundSystem = w("System audio", "Sistem sesi")
    static let soundMicrophone = w("Microphone", "Mikrofon")
    static let microphoneDenied = w("Kesit isn't allowed to use the microphone. Turn on Kesit in System Settings → Privacy & Security → Microphone.",
                                    "Mikrofon izni kapalı. Sistem Ayarları → Gizlilik ve Güvenlik → Mikrofon'dan Kesit'i aç.")
    static let startup = w("Startup", "Başlangıç")
    static let launchAtLogin = welcomeLogin
    static let permission = w("Screen Recording", "Ekran kaydı izni")
    static let permissionOn = w("Allowed", "Açık")
    static let permissionOff = w("Not allowed", "Kapalı")
    static let grant = w("Allow…", "İzin Ver…")
    static let shortcuts = w("Shortcuts", "Kısayollar")
    static let shortcutsHelp = w("Click a shortcut, then press the new keys. ⌫ removes it, ⎋ cancels.", "Değiştirmek için tıklayıp yeni tuşlara bas. ⌫ kısayolu kaldırır, ⎋ vazgeçer.")
    static let pressKeys = w("Press the keys…", "Tuşlara bas…")
    /// The same with the way out, to be heard.
    static let pressKeysSpoken = w("Press the new keys. Delete removes the shortcut, Escape cancels.", "Yeni tuşlara bas. Sil tuşu kısayolu kaldırır, Escape tuşu vazgeçer.")
    static let needsModifier = w("Include ⌘, ⌥ or ⌃", "⌘, ⌥ ya da ⌃ ile birlikte bas")
    static let needsModifierSpoken = w("Include Command, Option or Control","Komut, Option ya da Kontrol ile birlikte bas")
    static let none = w("None", "Yok")
    static let takenByApp = w("Used by another app", "Başka bir uygulama kullanıyor")
    static let takenBySystem = w("Used by macOS", "macOS bu kısayolu kullanıyor")
    static let takenHere = w("Already used in Kesit", "Kesit'te başka bir iş için kullanılıyor")
    /// "Kesit 1.0.0 is free and open source", with the last words as the link to the source.
    static func about(_ version: String) -> (words: String, link: String) {
        (w("Kesit \(version) is free and", "Kesit \(version) ücretsiz ve"), w("open source", "açık kaynaklı"))
    }

    // Messages
    static let permissionTitle = w("Kesit needs Screen Recording permission", "Kesit'in ekran kaydı iznine ihtiyacı var")
    static let permissionText = w("Without it, Kesit can't see the screen, so it can't capture anything. Turn on Kesit in System Settings → Privacy & Security → Screen & System Audio Recording. If macOS asks, choose Quit & Reopen. If it's already on, click Reopen Kesit.",
                                  "Bu izin olmadan Kesit ekranı göremez, hiçbir şey çekemez. Sistem Ayarları'nda Gizlilik ve Güvenlik → Ekran ve Sistem Sesi Kaydı bölümünden Kesit'i aç. macOS sorarsa “Çık ve Yeniden Aç”ı seç. İzin zaten açıksa Kesit'i yeniden başlat.")
    static let openSystemSettings = w("Open System Settings", "Sistem Ayarları'nı Aç")
    static let relaunch = w("Reopen Kesit", "Kesit'i Yeniden Başlat")
    static let captureFailed = w("The screen couldn't be captured", "Görüntü alınamadı")
    static let saveFailed = w("The file couldn't be saved", "Dosya kaydedilemedi")
    static let onlyCopied = w("Copied, but the file couldn't be saved", "Kopyalandı ama diske yazılamadı")
    static let copyFailed = w("Couldn't copy", "Kopyalanamadı")
    static let copyFailedDetail = w("The clipboard is unchanged. The file may have been moved or deleted.", "Pano değişmedi. Dosya taşınmış ya da silinmiş olabilir.")
    static let recentGone = w("The last capture isn't there anymore", "Son çekim yerinde yok")
    static let recentGoneDetail = w("The file may have been moved or deleted.", "Dosya taşınmış ya da silinmiş olabilir.")
    static let drawingFailed = w("The drawing couldn't be opened", "Çizim açılamadı")
    static let drawingNotWritten = w("The drawing couldn't be saved", "Çizim yazılamadı")
    static let drawingNotWrittenDetail = w("The disk may be full. Your drawing is still here: free up some space and try again, or press ⎋ to discard it.",
                                           "Diskte yer kalmamış olabilir. Çizimin duruyor: yer açıp yeniden dene ya da ⎋ ile vazgeç.")
    static let filmFailed = w("The demo video couldn't be recorded", "Tanıtım videosu kaydedilemedi")
    static let recordingFailed = w("The video couldn't be recorded", "Video kaydedilemedi")
    static let recordingUnfinished = w("The end of the file couldn't be written, so the video won't open.", "Dosyanın sonu yazılamadığı için video açılmıyor.")
    static let recordingCutShort = w("The recording ended early", "Video kaydı yarıda kesildi")
    static let noRoom = w("Not enough disk space to record", "Diskte yer az, kayıt başlamadı")
    static func noRoomDetail(_ free: Int64) -> String {
        w("\(size(free)) is free, and a recording needs at least \(size(DiskSpace.toBegin)). Free up some space and try again.",
          "\(size(free)) boş yer var, kayıt için en az \(size(DiskSpace.toBegin)) gerekiyor. Yer açıp yeniden dene.")
    }
    static let stoppedForRoom = w("The disk was almost full, so the recording was stopped. Everything up to then is saved.", "Diskte yer azaldığı için kayıt durduruldu. Buraya kadarı kaydedildi.")
    static let diskIsFull = w("The disk is full.", "Diskte yer kalmadı.")
    static let filmCutShort = w("The demo recording ended early", "Tanıtım kaydı erken bitti")
    private static func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file).locale(Words.locale)) }
    static let recordingLost = w("An unfinished video couldn't be recovered", "Yarıda kalan video kurtarılamadı")
    static func recordingLostDetail(_ name: String) -> String {
        w("Kesit quit while recording. The end of “\(name)” wasn't written, so it won't open. Click to see the file.",
          "Kesit kayıt sürerken kapandı. “\(name)” dosyasının sonu yazılamadığı için açılmıyor. Dosyayı görmek için tıkla.")
    }
    static func recordingTriedDetail(_ name: String) -> String {
        w("Kesit quit while recording. “\(name)” couldn't be recovered after three tries. Click to see the file.",
          "Kesit kayıt sürerken kapandı. “\(name)” üç açılışta da kurtarılamadı. Dosyayı görmek için tıkla.")
    }
    static let recordingLostNoFile = w("Kesit quit while recording, and no file was left. Click to dismiss.", "Kesit kayıt sürerken kapandı, geriye dosya kalmadı. Bu bildirimi kapatmak için tıkla.")
    static let filmFound = w("An unfinished demo recording was found", "Yarıda kalan tanıtım kaydı duruyor")
    static func filmFoundDetail(_ name: String) -> String { w("Kesit quit while recording. Click to edit “\(name)”.", "Kesit kayıt sürerken kapandı. “\(name)” kaydını düzenlemek için tıkla.") }
    static let filmLost = w("An unfinished demo recording couldn't be recovered", "Yarıda kalan tanıtım kaydı kurtarılamadı")
    static let ok = w("OK", "Tamam")
}

/// Where the links lead.
enum Links {
    static let source = URL(string: "https://github.com/yyurduseven/kesit-app")!
}
