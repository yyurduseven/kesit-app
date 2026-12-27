# Kesit

A small, free menu bar app for the Mac: screenshots, screen recordings, text from the screen, and demo videos that zoom in where you click. It stays small, under 30 MB of memory while it waits, and it never goes online.

**[Download for Mac](https://github.com/yyurduseven/kesit-app/releases/latest/download/Kesit.dmg)** · [kend.app/kesit](https://kend.app/kesit/) · macOS 15 or later, Apple silicon and Intel (Intel tried only through Rosetta so far)

![An area of the screen with an arrow, a box, a highlight and a blurred line drawn on it](images/drawing.png)

*(The pictures show a made-up desktop, drawn by the app's own tests.)*

## What it does

- **Copy or save an area.** The screen freezes, you drag, and the picture is on the clipboard or in your folder. With several displays, each is captured at its own resolution. A magnifier beside the pointer shows the exact pixel where the picture ends; release with ⇧ held to adjust the area with the arrow keys, one pixel at a time.
- **Draw on it.** A preview appears in the corner for three seconds, or longer if you change it in Settings. Click it to add arrows, boxes, text, highlights or a blur, or drag it straight into another app. The blur is made of coarse averages with noise on top, so it can't simply be sharpened back.
- **Copy text.** Drag over any text on the screen, in a picture or a video, and it is on the clipboard. QR codes give their link. It reads the languages your Mac is set to, and always English, German and Turkish.
- **Record the screen**, all of it or an area, without sound, with the Mac's sound or with your microphone. Quiet speech is brought up to a normal level.
- **Record a demo video.** Kesit follows the pointer and zooms in where you click. In the editor you move the zooms, choose a background and a size, and export for a website, YouTube, Reels or an App Store preview.

![Kesit Demo Editor with a recording, its zooms on a timeline, and the settings beside it](images/demo-editor.png)

If the folder can't be written to, a capture waits and is saved later by itself. If the disk is nearly full, a recording stops while there is still room to close the file.

## Shortcuts

| | |
|---|---|
| ⌥⌘5 | Copy an area |
| ⌥⌘7 | Save an area |
| ⌥⌘6 | Capture the full screen |
| ⌥⌘8 | Capture a window |
| ⌥⌘4 | Copy text |
| ⌥⌘0 | Record an area |
| ⌥⌘9 | Record the full screen |

Everything is in the menu too, and every shortcut can be changed in Settings. If another app already uses a shortcut, Kesit says so.

### Without a mouse

- **Choosing an area:** the arrow keys move a crosshair by one pixel, with ⇧ by 10 and with ⌥ by 100. Space sets the first corner, the arrow keys then size the area, and ↩ captures it. Each arrow key moves one edge, which the magnifier names; space again takes hold of the other corner and its two edges. ⇥ goes to the next display, ⎋ cancels.
- **Choosing a window:** ⇥ and ⇧⇥ go through the windows, front to back, and ↩ captures the one that is lit.
- **The last capture:** Draw on Last Capture in the menu opens it for drawing; after a video, the same place says Open Last Video.
- **Drawing:** 1 to 6 choose a tool, and space puts its mark in the middle of the picture. The arrow keys move it, with ⇧ farther, and with ⌥ they resize it; an arrow keeps its tip in place. ↩ leaves it there and ⎋ removes it. Text is typed first and moved then. Only the pen needs a mouse or trackpad. ⌘Z undoes, ⇥ moves along the toolbar, and space or ↩ presses the button with the ring around it. With no mark in hand, ↩ copies and closes, ⌘S saves, and ⎋ cancels.

In the demo editor, space plays and ⌘E adds a zoom. ↑ and ↓ choose a zoom, one of its ends or a trim handle, and ← and → move it, farther with ⇧. ⌥ with the arrow keys moves the spot the chosen zoom looks at, and ⌫ deletes that zoom. Until you choose something with ↑ or ↓, ← and → step through the video frame by frame. VoiceOver reads every part of the timeline, and you can move the parts with it.

## Install

1. Open the DMG and drag Kesit to Applications.
2. Open it. A window explains the one permission it needs and asks whether Kesit should open at login.

The app is signed with a Developer ID and notarized by Apple. To check the download, compare `shasum -a 256 Kesit.dmg` with `Kesit.dmg.sha256` on the [release page](https://github.com/yyurduseven/kesit-app/releases/latest).

To remove it, quit Kesit and drag it to the Trash. What it leaves behind, if you want that gone too: `~/Library/Application Support/com.kend.kesit`, `~/Library/Caches/com.kend.kesit`, and `com.kend.kesit.plist` and `com.kend.kesit.tanitim.plist` in `~/Library/Preferences`. If the menu says that captures are waiting to be saved, save them first: they are in the first of these folders and nowhere else. Your captures are in `~/Pictures/Kesit`, unless you chose another folder.

## Permissions

- **Screen Recording** (System Settings → Privacy & Security → Screen & System Audio Recording). macOS shows the screen to an app only if you allow it. Without it Kesit can't capture anything. macOS asks from time to time whether Kesit may go on; that question comes from macOS and can't be turned off by the app.
- **Microphone**, only if you choose Microphone as the video sound.

Nothing else: no Accessibility, no Full Disk Access, no account.

## Privacy

Kesit has no network code. It sends no captures, no statistics and no crash reports, and it doesn't look for updates. `Scripts/check` looks for the usual networking calls in the finished app and fails if it finds one. The link to this page in Settings opens in your browser.

What it keeps on your Mac:

- your captures, in the folder you chose, and your settings;
- for the menu's Recent Captures: small previews of the last five, and copies of those among them that you only copied, in `~/Library/Caches/com.kend.kesit`;
- captures that couldn't be saved yet, until they are, in `~/Library/Application Support/com.kend.kesit`.

It doesn't count how you use it. If you want to know, `defaults write com.kend.kesit countsUse -bool YES` makes it write how many captures, recordings and drawings you made on which day into a file on your Mac, `usage.json` in the same folder.

A demo recording also stores where the pointer was and where it clicked. Keys are never recorded.

## Build it yourself

You need Xcode with Swift 6; it was last built with Xcode 26.6. There are no other dependencies.

```
git clone https://github.com/yyurduseven/kesit-app.git
cd kesit-app
Scripts/build-app              # build/Kesit.app for this Mac
Scripts/build-app --universal  # for Apple silicon and Intel
Scripts/check                  # tests, checks without a window, and drawings of every view
```

Without Kend's certificate the app is signed for your Mac only, and macOS asks for the Screen Recording permission again after each build. `KESIT_TEAM=<your team>` signs it with your own Developer ID.

- `Sources/KesitCore`: geometry, drawing, blurring, file names, the last captures. Testable without a screen.
- `Sources/Kesit`: the menu bar app, in AppKit. Drawing, Settings, text and picture work each run in a short-lived process, so the one in the menu bar stays small.
- `Sources/KesitText`: reading text, with macOS's own Vision.
- `Sources/KesitVideo`: what a recording still needs afterwards: loudness, and the last picture until the end.
- `Sources/KesitFilm`: demo videos: recorder, zooms, editor and export. `Sources/KesitTanitim` is its program.
- `Sources/KesitWords`: English or Turkish, by the language of the Mac.
- `Sources/KesitLook`: the colors small text is readable in, and how that is measured.

`Scripts/check` also runs the app's own checks (`HeadlessCheck.swift`), which print in Turkish: "tamam" means passed, "HATA" failed.

## Türkçe

Kesit, Mac için küçük ve ücretsiz bir menü çubuğu uygulaması: ekran görüntüsü, ekran videosu, ekrandaki yazıyı kopyalama ve tıkladığın yere yakınlaşan tanıtım videoları. Beklerken 30 MB'tan az bellek kullanır ve hiçbir zaman internete çıkmaz. Mac'in dili Türkçeyse Kesit de Türkçe konuşur.

[İndir](https://github.com/yyurduseven/kesit-app/releases/latest/download/Kesit.dmg), Uygulamalar'a sürükle, aç. Tek istediği izin ekran kaydı; mikrofonu yalnız video sesi olarak seçersen sorar. macOS 15 ve üstü, Apple çipi ve Intel.

## License

[MIT](LICENSE). The Kesit name and icon are not covered by the license.
