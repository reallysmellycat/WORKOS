# LINE Mirror: feasibility report

Status: Phase 1 deliverable, revised 2026-11-30. The project is now **two products**:

- **iPhone:** a translated conversation companion with as much automation as iOS legitimately allows.
- **Desktop:** a more fully automated mirror that reads LINE for Mac/Windows through screen recognition.

How sure each claim is:
- **[Confirmed]**: documented platform behaviour that has been stable for years.
- **[Verify]**: very likely true, but it needs a check on a real device with the current LINE version.
- **[Unknown]**: only a test will tell. The capture spike (§6) exists to answer these.

---

## 1. The short answer

**iPhone: the full vision can't be built.** No iOS app can read another app's notifications or messages in the background, and LINE has no API for personal chats. Products that claim otherwise use a reverse-engineered LINE protocol. That breaks LINE's terms, puts your account at risk and bypasses LINE's end-to-end encryption. The best legitimate iPhone version reads LINE's screen *while LINE is open* (screen broadcast + on-device OCR) and imports LINE's own chat export.

**Desktop: much closer to the vision.** LINE for Mac/Windows stays signed in and receives every message in real time. A desktop app with screen-recording permission can read the LINE window continuously, even when other windows cover it, with no extra tap per session. It can also watch the chat list for new messages in *every* chat. One honest catch: reading a chat's full contents means having it open, and **opening a chat in LINE sends read receipts (既読)** to the people in it. §3 explains how the design handles this.

**Update 2026-12-01: the desktop capture risk is largely resolved.** LINE for Mac exposes exact text through the macOS Accessibility API: the whole chat list plus the full rows of the open chat (§3.2). The remaining iPhone question (does LINE blank screen recordings?) is still open.

**The biggest risk is capture, not interface.** We don't yet know whether (a) LINE hides its content from screen capture, (b) LINE for Mac exposes message text through the Accessibility API, or (c) OCR of LINE's layout is accurate enough. So **no UI design work starts until the capture spike passes** (§6).

---

## 2. iPhone research

### 2.1 Notification access [Confirmed]
- iOS has no API that lets an app read another app's notifications. Nothing on iOS matches Android's notification listener.
- **Notification Service / Content Extensions** only run for *your own app's* notifications, sent from *your* server. They never see LINE's.
- Shortcuts' "When I get a message" trigger covers Apple's Messages app only. Focus filters and Screen Time APIs expose no content.
- **Conclusion:** notification-based capture is impossible on iOS. It is possible on Android.

### 2.2 Screen capture: ReplayKit [Confirmed, with device risks]
- A **Broadcast Upload Extension** receives frames of the **whole screen, including other apps**, after you start a broadcast from Control Center or an in-app button. iOS shows a red indicator throughout, and you can stop it any time.
- The extension keeps running while LINE is in front. Its memory limit is about **50 MB [Verify]**, so OCR must be sparing: 1–2 frames per second, skip frames that haven't changed, scale images down.
- **Apple Vision OCR supports Japanese** on device (iOS 16+). Only its "accurate" mode handles Japanese. [Confirmed]
- **Risk [Unknown]:** apps can detect screen capture and hide their content. Whether LINE does is the first thing to test (§6).
- Each session needs one tap to start. The broadcast also stops if the phone locks or iOS needs the memory.

### 2.3 Background execution [Confirmed]
- iOS apps don't run continuously in the background. Background tasks are short, scheduled by iOS, and can't read other apps.
- Only the broadcast extension runs while you use LINE. Translation happens in the main app the next time you open it, unless Apple's Translation framework turns out to work inside the extension. **[Unknown]**

### 2.4 Share extension [Confirmed]
- It receives text, images and files you share to it. LINE's export file and screenshots both arrive this way. Copy-and-paste of single messages also works.

### 2.5 Custom keyboard [Confirmed]
- A keyboard can **insert text into LINE's message box**. You type English, and Japanese goes into LINE.
- It can only see the text field you're typing in, **not the chat**. It needs "Allow Full Access" to reach the network or the shared app data. Whether LINE's input field accepts custom keyboards needs checking. **[Verify]**

### 2.6 LINE's official APIs [Confirmed]
- **Messaging API:** only for LINE Official Accounts (bots). A bot sees only messages sent *to it*, or in groups it has been invited into. It can't see your personal chats.
- **LINE Login / Social API:** sign-in and profile only. **LINE Notify** shut down on 31 March 2025.
- **There is no supported API for personal account messages, on any platform.**
- A translation bot added to group chats is possible, but everyone sees it, it doesn't work in 1:1 chats, and it needs a server. Rejected for v1.

### 2.7 LINE's own export [Verify]
- Each chat has ≡ → Settings → **Export chat history** (トーク履歴を送信). It produces a `.txt` file with date lines and `time<TAB>sender<TAB>message` lines. Multi-line messages are quoted. The file doesn't say which sender is you, so the app asks once.
- The parser is built from the documented format and still **needs a real export to confirm it**.

### 2.8 Translation [Confirmed]
- **Apple Translation** (iOS 18+ / macOS 15+ for programmatic use): free and on device, ja↔en. It translates one message at a time, so it's weaker on tone and context.
- **Apple Foundation Models** (iOS/macOS 26, Apple Intelligence devices): an on-device language model that can use conversation context and tone rules. Free. Japanese quality **[Verify]**.
- **Optional cloud LLM** using your own key (stored in the Keychain): best quality, but messages leave the device. Off by default and always disclosed.

### 2.9 Rules and policy
- **App Store:** screen-broadcast apps are allowed. Whether this specific use would pass review is **[Unknown]**. Personal use via Xcode or TestFlight avoids review.
- **LINE's terms** ban unauthorised access to their service and reverse engineering. Reading your own screen and using LINE's own export are not access to LINE's servers, and nothing here talks to LINE's servers. This is not legal advice.
- Your contacts haven't agreed to translation. Their messages stay on your device unless you switch on a cloud provider.

---

## 3. Desktop research

### 3.1 LINE desktop clients [Confirmed / Verify]
- LINE for Mac and LINE for Windows are official apps. While running and signed in, they receive all chats in real time. [Confirmed]
- How much **older history** appears after signing in on a desktop has changed across LINE versions. **[Verify]** with your account. Old history can still come in through LINE's export (§2.7).
- LINE limits how many desktop devices can be signed in at once. **[Verify]**

### 3.2 Capture options on macOS
| Method | What it gives | Status |
|---|---|---|
| **Accessibility API** (the API screen readers use) | Exact message text, with no OCR errors | **✅ Confirmed on a real Mac (2026-12-01).** LINE for Mac (English UI) labels every chat-list row (name, group size, unread count, preview, date) and every message row of the open chat (sender, text, time, "Read"), plus day separators. **This is now the primary desktop capture method; OCR becomes the fallback.** |
| **ScreenCaptureKit window capture + Vision OCR** | The LINE window's pixels, even when other windows cover it (not when minimised) | Works in principle [Confirmed]. Whether LINE blocks capture is **[Unknown]**, answered by `snap` |
| Notification Center database | Notification previews | **Rejected:** undocumented, needs Full Disk Access, and breaks between macOS versions |
| **Chat list OCR** | Every chat's name, last-message preview, time and unread badge, *without opening the chat* | Same mechanism as window capture |

Permissions: Screen Recording (macOS asks you to re-confirm it from time to time [Verify current interval]). Accessibility is needed only if the AX route works or we automate clicks.

### 3.3 What "fully automated" means on desktop, honestly
1. **The open chat:** mirrored continuously and automatically. ✅
2. **All other chats:** the chat list shows when something new arrives, and a short preview. ✅ (partial text)
3. **Full text of other chats** requires opening them. The app *could* click through unread chats automatically using Accessibility, **but that marks them as read (既読) for the sender**. It would be an explicit opt-in mode with a clear warning, never the default.
4. **Sending:** the app can put translated Japanese on the clipboard or into LINE's input box. It never presses Send for you.

### 3.4 Windows (later)
- UI Automation (Windows' accessibility API), Windows.Graphics.Capture and Windows' built-in OCR (Japanese with the language pack) give the same capabilities as on Mac.
- Windows also has an official, user-approved API for reading other apps' notifications (`UserNotificationListener`). It only helps if LINE for Windows uses standard Windows notifications. **[Unknown]**
- Mac comes first because it reuses the Swift core directly. Windows would need C#/.NET or similar.

### 3.5 LINE WORKS (added 2026-12-14)
LINE WORKS is a **separate business chat service** with its own accounts, apps and admin console. It isn't a mode of LINE.

- **Desktop app + Accessibility (preferred first test):** LINE WORKS has Mac and Windows apps. If the Mac app exposes message text like LINE does, the same approach works with no admin rights and no server. **[Unknown]**, answered by `line-capture-spike ax --app "LINE WORKS"`.
- **Official API:** unlike LINE, LINE WORKS has a developer API **[Confirmed]**. Its Bot API only delivers messages sent *to a bot* or posted in rooms the bot has been added to. It needs **an admin** to register the bot and **an HTTPS server** to receive messages. That conflicts with the "no server" goal and is visible to everyone in the room. There's no supported API for reading a user's own 1:1 chats. Admin message-log / audit exports may exist on some plans. **[Verify]** with your admin console before relying on it.
- **Policy:** LINE WORKS chats are company data. Check your company's policy before mirroring them, and keep everything on-device (the default design).
- **Same core:** the message model, merger and translation layer are shared. Only a LINE WORKS label parser is new, written once its accessibility labels have been seen.

---

## 4. Feature matrix

| Feature | iPhone | Desktop (Mac) |
|---|---|---|
| Read whole inbox automatically in background | **Impossible** | **Partial:** chat list (new-message alerts + previews) automatically; full text of the open chat |
| Mirror the open chat live | **Possible** while a broadcast runs (1 tap per session) [risk: LINE hides content] | **Possible**, continuous [risk: LINE blocks capture] |
| Exact text without OCR | No | **[Unknown]** via Accessibility |
| Read LINE notifications | **Impossible** | **Rejected** (no supported API on Mac); possible API on Windows |
| Import full history with exact times | **Possible** (LINE export) [Verify] | Same file |
| Screenshot import | **Possible** | **Possible** |
| Auto-open chats to read them | **Impossible** | **Possible, opt-in only** (sends 既読) |
| Sender names in groups | Partial (OCR of name labels) | Partial (OCR) or exact (AX) |
| Unread counts matching LINE | **Impossible** | **Possible** (badges in chat list) |
| Know about new messages while LINE closed | **Impossible** | Only while LINE desktop is running (the Mac must be awake) |
| Natural ja→en translation with context | **Possible** | **Possible** |
| Type English, Japanese inserted into LINE | **Possible** (custom keyboard) [Verify] | **Possible** (clipboard / paste into LINE) |
| Send messages automatically | **Impossible** | Technically possible via UI automation, **deliberately not built** |

---

## 5. Recommended architecture

```
LineMirrorCore (Swift package, Foundation only — runs on iOS, macOS, Linux CI)
  • message model with provenance (source, timestamp precision, OCR confidence, gap markers)
  • LINE export parser · chat-screen layout parser · transcript merger (dedupe/order)
  • translation service + cache + provider protocol + prompt rules
        ▲                                     ▲
iPhone app (SwiftUI)                    Mac app (SwiftUI, menu bar + window)
  • Broadcast extension: Vision OCR       • ScreenCaptureKit window capture
  • Share extension: export/screenshots   • Accessibility reader (if LINE exposes text)
  • Keyboard extension: outgoing          • Chat-list watcher (new messages, previews)
  • Apple Translation / Foundation Models • Apple Translation / Foundation Models
  • SQLite in App Group, Data Protection  • SQLite, FileVault
```

- **No server and no account.** A later option: the Mac mirror syncs translated conversations to the iPhone app through the user's own iCloud private database (CloudKit). That's free and end-to-end within the user's Apple account, and it would give the iPhone a "full inbox" whenever the Mac is running. **[Verify]** that the free tier and privacy fit.
- The platform-specific parts stay thin. An Android version would port the core and use Android's notification listener for real background capture.
- **Nothing is invented:** every message records its source. When two captures don't connect, a visible "messages may be missing here" marker appears instead of a guess.

---

## 6. Capture first: the go/no-go gate

The interface isn't designed until capture is proven. The tool for this is `line-mirror/spike` (`line-capture-spike`), a command-line program for the Mac that reuses the core parser and merger.

**Desktop tests (LINE for Mac):**
1. `line-capture-spike windows`: is the LINE window visible to screen capture?
2. `line-capture-spike ax`: does LINE expose message text through Accessibility? (If yes, we get exact text.)
3. `line-capture-spike snap --raw --crop …`: one OCR'd frame of the chat pane. Is the text right? Are directions right?
4. `line-capture-spike watch --crop …`: leave it running while messages arrive and while you scroll. Do new messages appear once, in order, within a few seconds?

**iPhone tests (no iOS app needed yet):**
5. Make an iPhone screen recording of a LINE test chat, scrolling up and down. If the recording shows the chats and not a black screen, run `line-capture-spike video recording.mov`. That's the same Vision OCR and the same parser the iOS broadcast extension will use.
6. `line-capture-spike image IMG_1.png IMG_2.png …` on screenshots.

**Pass criteria** (on a non-sensitive test chat of about 30 mixed ja/en messages):
- ≥ 95% of messages captured with correct text (small OCR slips allowed) and the correct direction.
- No duplicates and correct order after scrolling up and down.
- New desktop messages appear within 5 seconds.
- No invented messages. Gaps are marked.

**Outcomes:**
- **Desktop passes, iPhone passes:** build both, desktop first.
- **Desktop passes, iPhone blocked** (LINE blanks recordings): desktop is the main product. The iPhone app works with export, screenshots, keyboard, and later reads the Mac's mirror through iCloud.
- **Desktop blocked:** fall back to the iPhone plan and reassess.

---

## 7. Cost

**Running cost: ¥0/month** with on-device OCR and translation. No servers.

| Item | Cost |
|---|---|
| Xcode, Swift, Vision, ScreenCaptureKit, Translation | Free |
| A Mac | Needed for both versions (to build the iPhone app, and to run the desktop mirror) |
| Desktop mirror running | The Mac must be on and awake with LINE open (electricity only) |
| iPhone app on your own phone | Free Apple ID works with a 7-day re-sign; extensions/app groups may need the paid program [Verify] |
| Apple Developer Program (TestFlight, App Store, CloudKit sync) | US$99/year (charged in yen in Japan) |
| CI (GitHub Actions) | Free (public repo) |
| Optional cloud LLM translation | Your own key, pay-as-you-go; typically well under ¥1 per message; off by default |

**Effort** (one developer working with Claude, after the spike passes): desktop mirror MVP 2–3 weeks · iPhone companion 4–6 weeks · keyboard 1 week · testing throughout.

---

## 8. Plan

0. ✅ Core logic (parsers, merger, translation layer), tested in CI.
1. **Now: capture spike** (§6), run on your Mac and with your iPhone recordings. Tune `ChatLayout` from the `--raw` output.
2. Decide based on the gate results.
3. Desktop MVP: menu-bar app, live mirror of the open chat, chat-list watcher, on-device translation, local encrypted store.
4. Interface design for both (only now), built around what capture really produces.
5. iPhone companion: share/export import, then the broadcast extension, then the keyboard.
6. Testing: an OCR accuracy set (synthetic or consented screenshots, never committed), duplicate/order tests, memory profiling of the iOS extension, permission-denied paths.

**This repository is public.** Never commit real chats, exports, screenshots or `--raw` output from real conversations.
