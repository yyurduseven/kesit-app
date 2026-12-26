import Foundation
import KesitWords

private func w(_ english: String, _ turkish: String) -> String { Words.text(english, turkish) }

/// Every text of the editor and the recorder, in one place.
enum T {
    static let appName = w("Kesit Demo Editor", "Kesit Tanıtım")
    static let play = w("Play", "Oynat")
    static let pause = w("Pause", "Duraklat")
    static let export = w("Export Video", "Videoyu Kaydet")
    static let exporting = w("Exporting", "Kaydediliyor")
    static let cancel = w("Cancel", "Vazgeç")
    static let show = w("Show in Finder", "Finder'da Göster")
    static func saved(_ name: String) -> String { w("Exported: \(name)", "Kaydedildi: \(name)") }
    static let exportFailed = w("The video couldn't be exported", "Video kaydedilemedi")
    static let openFailed = w("This recording couldn't be opened", "Bu kayıt açılamadı")
    static let openFailedText = w("A file is missing, or the recording was never finished.", "Dosya eksik ya da kayıt yarım kalmış.")
    static let ok = w("OK", "Tamam")
    static let partKept = w("What was recorded is in the save folder; double-click the file to open it.", "O ana kadarki bölüm kayıt klasöründe duruyor, çift tıklayınca açılır.")
    static let saveFailed = w("Your changes couldn't be saved", "Değişiklikler kaydedilemedi")
    static let saveFailedText = w("The recording may have been deleted, or the disk may be full. If you close now, your latest changes will be lost.",
                                  "Kayıt silinmiş ya da diskte yer kalmamış olabilir. Kapatırsan son değişiklikler kaybolur.")
    static let closeAnyway = w("Close Anyway", "Yine de Kapat")
    static let keepOpen = w("Keep Open", "Açık Bırak")

    static let format = w("Size", "Boyut")
    static let wide = w("Landscape 16:9", "Yatay 16:9")
    static let wideName = w("YouTube, web", "YouTube, site")
    static let tall = w("Portrait 9:16", "Dikey 9:16")
    static let tall4K = w("Portrait 4K", "Dikey 4K")
    static let square = w("Square 1:1", "Kare 1:1")
    static let square4K = w("Square 4K", "Kare 4K")
    static func rate(_ rate: Int) -> String { w("\(rate) fps", "\(rate) kare/sn") }
    static let whole = w("Fit", "Tamamı görünsün")
    static let fills = w("Fill", "Ekranı doldur")
    /// What the two of them decide, for VoiceOver: on the screen their words are enough.
    static let fitting = w("How the recording fits", "Kaydın yerleşimi")
    static let fillsHelp = w("The picture reaches the edges, and the camera follows the pointer.", "Görüntü kenarlara kadar büyür, kamera imleci izler.")
    /// With tenths: "between 15 and 30, now 30" was said of 30.3 seconds.
    static func previewLength(_ seconds: Double) -> String {
        let length = Words.decimal(seconds)
        return w("App previews must be 15 to 30 seconds long. This one is \(length) seconds.", "App Store önizlemesi 15 ile 30 saniye arasında olmalı. Şu an \(length) saniye.")
    }

    static let backdrop = w("Background", "Arka plan")
    static let ownColor = w("Custom color", "Kendi rengin")
    static let picture = w("Picture…", "Resim Seç…")
    static let backdropPicture = w("Choose a background picture", "Arka plan için resim seç")
    // The backgrounds to choose from, in their order.
    static let violet = w("Violet", "Mor")
    static let blue = w("Blue", "Mavi")
    static let green = w("Green", "Yeşil")
    static let orange = w("Orange", "Turuncu")
    static let night = w("Night", "Gece")
    static let sand = w("Sand", "Kum")
    static let silver = w("Silver", "Gümüş")
    static let white = w("White", "Beyaz")
    static let black = w("Black", "Siyah")
    static let solidBlue = w("Solid blue", "Düz mavi")
    static let margin = w("Margin", "Pay")
    static let corner = w("Corners", "Köşe")
    static let shadow = w("Shadow", "Gölge")

    static let pointer = w("Pointer", "İmleç")
    static let showsPointer = w("Show pointer", "İmleci göster")
    static let hidesStillPointer = w("Hide when still after a click", "Tıklamadan sonra durunca gizle")
    static let hidesStillPointerHelp = w("When the pointer stays where it clicked, it fades so the text under it can be read, and comes back when it moves.",
                                         "İmleç tıkladığı yerde kalınca altındaki yazı okunsun diye yavaşça kaybolur, kımıldayınca geri gelir.")
    static let size = w("Size", "Boyut")
    static let pointerSize = w("Pointer size", "İmleç boyutu")
    static let smoothing = w("Smoothness", "Yumuşaklık")

    static let zoom = w("Selected zoom", "Seçili yakınlaşma")
    static let zooms = w("Zooms", "Yakınlaşmalar")
    static let zoomHelp = w("Click a zoom in the timeline, then drag it to move it, drag its ends to resize it, or press ⌫ to delete it. Double-click an empty area to add one.",
                            "Zaman çizelgesinde bir yakınlaşmaya tıkla: sürükleyip taşı, uçlarından uzat, ⌫ ile sil. Boş yere çift tıklayınca yenisi eklenir.")
    static let closeness = w("Zoom level", "Yakınlık")
    static let follows = w("Follow the pointer", "İmleci izle")
    static let placeHelp = w("Click or drag in the preview to choose where to zoom in, or hold ⌥ and press the arrow keys.",
                             "Bakılacak yeri seçmek için görüntüye tıkla, sürükle ya da ⌥ ile ok tuşlarına bas.")
    static let addZoom = w("Add Zoom", "Yakınlaşma Ekle")
    static let addZoomHere = w("Double-click to add a zoom", "Yakınlaşma eklemek için çift tıkla")
    static let deleteZoom = w("Delete Zoom", "Yakınlaşmayı Sil")
    static let resetZooms = w("Reset Zooms to Clicks", "Tıklamalara Göre Yeniden Yerleştir")
    static let trimHelp = w("Drag the yellow handles to trim the start and end.", "Baştan ve sondan kırpmak için sarı uçları sürükle.")
    static let keysHelp = w("With the keyboard: ↑ and ↓ choose a zoom or a handle, ← and → move it, farther with ⇧.",
                            "Klavyeyle: ↑ ve ↓ yakınlaşma ya da uç seçer, ← ve → onu taşır, ⇧ ile daha uzağa gider.")
    /// The same without signs, to be heard.
    static let keysHelpSpoken = w("The up and down arrow keys choose a zoom or a handle. Left and right move it, farther with Shift.",
                                  "Yukarı ve aşağı ok yakınlaşma ya da uç seçer. Sol ve sağ ok onu taşır, Shift ile daha uzağa gider.")

    // The timeline and the preview in words, for VoiceOver.
    static let timeline = w("Timeline", "Zaman çizelgesi")
    static let preview = w("Preview", "Önizleme")
    static let playhead = w("Playhead", "Oynatma konumu")
    static let filmStart = w("Start of the video", "Videonun başı")
    static let filmEnd = w("End of the video", "Videonun sonu")
    static func zoomName(_ number: Int) -> String { w("Zoom \(number)", "\(number). yakınlaşma") }
    static func zoomStart(_ number: Int) -> String { w("Start of zoom \(number)", "\(number). yakınlaşmanın başı") }
    static func zoomEnd(_ number: Int) -> String { w("End of zoom \(number)", "\(number). yakınlaşmanın sonu") }
    /// Both times end in "saniye", so the Turkish endings are always these.
    static func zoomPlace(_ scale: String, _ start: String, _ end: String) -> String { w("\(scale) times, from \(start) to \(end)", "\(scale) kat, \(start)den \(end)ye kadar") }
    /// "2.4 seconds", "1 minute 5.0 seconds": "0:02.4" would be read as three numbers.
    static func spoken(_ time: Double) -> String {
        let tenths = Int(max(0, time) * 10 + 0.5), minutes = tenths / 600, seconds = Words.decimal(Double(tenths % 600) / 10)
        let rest = w("\(seconds) seconds", "\(seconds) saniye")
        return minutes == 0 ? rest : w("\(Words.count(minutes, "minute", "minutes")) \(rest)", "\(minutes) dakika \(rest)")
    }
    static func position(_ now: String, _ whole: String) -> String { w("\(now) of \(whole)", "\(now), toplam \(whole)") }
    static let lookLeft = w("Move Zoom Area Left", "Yakınlaşılan Yeri Sola Kaydır")
    static let lookRight = w("Move Zoom Area Right", "Yakınlaşılan Yeri Sağa Kaydır")
    static let lookUp = w("Move Zoom Area Up", "Yakınlaşılan Yeri Yukarı Kaydır")
    static let lookDown = w("Move Zoom Area Down", "Yakınlaşılan Yeri Aşağı Kaydır")

    static let open = w("Open…", "Aç…")
    static let close = w("Close", "Kapat")
    static let undo = w("Undo", "Geri Al")
    static let redo = w("Redo", "Yinele")
    static let quit = w("Quit Kesit Demo Editor", "Kesit Tanıtım'dan Çık")
    static let file = w("File", "Dosya")
    static let edit = w("Edit", "Düzen")

    // What can go wrong
    static let noVideo = w("The recording couldn't be read.", "Kayıt okunamadı.")
    static let stopped = w("Canceled.", "Vazgeçildi.")
    static let notOpened = w("The file couldn't be opened.", "Dosya açılamadı.")
    static let notWritten = w("The video couldn't be written.", "Video yazılamadı.")
    static let endNotWritten = w("The end of the video couldn't be written.", "Videonun sonu yazılamadı.")
    static let noDisplay = w("The display couldn't be found.", "Ekran bulunamadı.")
    static func nothingRecorded(_ instead: String) -> String {
        instead.isEmpty ? w("Nothing was recorded: macOS sent no picture.", "Hiç görüntü kaydedilmedi: macOS hiçbir şey göndermedi.")
            : w("Nothing was recorded. macOS sent: \(instead).", "Hiç görüntü kaydedilmedi. macOS'un gönderdikleri: \(instead).")
    }
}
