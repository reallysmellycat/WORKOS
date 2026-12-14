# line-capture-spike

A Mac command-line tool that answers one question before any app is designed:
**can LINE messages actually be captured?** Everything runs on your Mac:
Apple Vision does the OCR, and nothing is uploaded.

## Setup (once)

1. Install **Xcode** from the Mac App Store (free), open it once, accept the licence.
2. Get this branch:
   ```bash
   git clone https://github.com/reallysmellycat/WORKOS.git
   cd WORKOS
   git checkout claude/line-mirror-ios-feasibility-wkbznp
   cd line-mirror/spike
   swift build -c release
   ```
3. The tool is now at `.build/release/line-capture-spike`. The examples below
   use `swift run -c release line-capture-spike …`, which also works.

Use a **test chat with nothing private in it** (for example, a chat with a friend
who agrees, or a group of your own accounts).

## Desktop tests (LINE for Mac open, signed in, not minimised)

```bash
swift run -c release line-capture-spike windows
```
LINE's window should be marked ★. The first run asks for **Screen Recording**
permission (System Settings → Privacy & Security → Screen & System Audio
Recording → turn on Terminal), then quit and reopen Terminal.

```bash
swift run -c release line-capture-spike ax
```
Shows whether LINE exposes message text through the Accessibility API. It
asks for **Accessibility** permission for Terminal the first time. If your
chat messages appear in the output, that's the best possible result.

```bash
swift run -c release line-capture-spike snap --raw --crop 0.33,0,0.67,1
```
One capture of the chat pane. `--crop x,y,w,h` keeps only the right-hand part
of the window (0.33 = the chat list takes the left third). Change it until only
the conversation remains: add `--save-frames out` and look at `out/frame-0001.png`.

```bash
swift run -c release line-capture-spike watch --crop 0.33,0,0.67,1
```
Live mirror. Send yourself messages, scroll up and down, switch chats.
Ctrl-C stops it.

## Phone mirror (read your LINE on the iPhone)

Your Mac reads LINE and translates it. Your iPhone shows the result.

1. On the Mac, LINE open and signed in, then in Terminal:
   ```bash
   cd ~/WORKOS/line-mirror/spike
   .build/release/line-capture-spike serve
   ```
   - macOS may ask "accept incoming network connections?". Click **Allow**.
   - It prints a **QR code**. Point the iPhone **Camera** at it and tap the link.
     (Or type one of the printed `http://…` links into Safari.)
2. In Safari: **Share → Add to Home Screen**. You now have a "Mirror" app icon.
3. Keep the Terminal window open. The Mac must be awake, on the same Wi-Fi.

Translation runs on the Mac with Apple Translation (macOS 26 or newer). The
first time, download the languages: System Settings → General → Language &
Region → Translation Languages → Japanese and English.

Only use this on your home Wi-Fi: the connection is not encrypted. To unpair
every phone, delete `~/Library/Application Support/LINE Mirror/token` and
restart `serve` (it makes a new QR code).

## iPhone tests (no iOS app needed)

1. On the iPhone: Control Center → Screen Recording → open the LINE test chat,
   scroll up slowly, then down, then stop. **If the video in Photos shows the
   chat (not black), that's the first pass.**
2. AirDrop the video to the Mac and run:
   ```bash
   swift run -c release line-capture-spike video ~/Downloads/RPReplay_xxx.MP4 --raw
   ```
3. Screenshots work too: `swift run -c release line-capture-spike image IMG_1.PNG IMG_2.PNG`

## What to send back

The terminal output (`--raw` shows positions, which is what's needed for tuning)
**from the test chat only**. Never commit real chats to this public repository;
`out/`, `*.png`, `*.mov` and `*.json` are git-ignored here for that reason.
