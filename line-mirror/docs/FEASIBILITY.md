# LINE Mirror: feasibility report (iOS + LINE)

Status: Phase 1 deliverable. Written 2026-11-30.

How sure each claim is:
- **[Confirmed]**: documented Apple or LINE behaviour that has been stable for years.
- **[Verify]**: very likely true, but it needs a check on a real iPhone with the current LINE version before we rely on it.
- **[Unknown]**: we cannot know without testing.

---

## 1. The short answer

**The full vision can't be built on iPhone.** No iOS app can quietly read your whole LINE inbox, or your LINE notifications, in the background. Apple doesn't allow it and LINE offers no API for personal chats. Any product claiming otherwise uses a private, reverse-engineered LINE protocol. That breaks LINE's terms, puts your account at risk and bypasses LINE's end-to-end encryption (Letter Sealing). We won't build that.

**The closest version that works** gets close to "automatic" while LINE is open in front of you:

1. **Live Mirror (screen broadcast + on-device OCR).** You start it once from Control Center (one tap; iOS shows a red recording indicator). While it runs, everything LINE shows on screen is read with Apple's Vision OCR on the phone and rebuilt as a translated conversation. Scrolling up through old messages fills in history. This is the main way messages get in.
2. **Chat history import.** LINE has its own "Export chat history" feature (トーク履歴を送信). It produces a text file with senders, dates and times. You share that file to LINE Mirror and the whole conversation is imported in one go. **[Verify]** that the option is still in your LINE version.
3. **Screenshot import** from the share sheet, for single moments.
4. **Paste**, as a manual fallback.
5. **Outgoing:** a LINE Mirror keyboard. You type English and the Japanese translation is inserted straight into LINE's message box. You still press Send in LINE yourself.

What you give up compared to the vision: messages that arrive while LINE is closed are **not** captured until you open that chat in LINE with Live Mirror running, or import the history. LINE Mirror can't alert you to new LINE messages; LINE's own notifications still do that.

**On Android, the original vision is mostly possible.** Android's `NotificationListenerService` lets an app the user has authorised read the text of incoming LINE notifications in the background. That's a strong reason to keep the core logic platform-neutral (see §4).

---

## 2. Research findings

### 2.1 Notification access [Confirmed]
- iOS has **no API that lets an app read another app's notifications**. Nothing on iOS matches Android's notification listener. A notification belongs to the app that sent it.
- **Notification Service Extensions** run only for *your own app's* push notifications, delivered by *your* server through APNs. They never see LINE's notifications.
- **Notification Content Extensions** are the same: they only handle your own app's notification categories.
- Shortcuts' "When I get a message" trigger works only for Apple's Messages app, not LINE. Focus filters and Screen Time APIs don't expose notification content.
- **Conclusion:** priority B ("notification-based ingestion") is **impossible on iOS** and possible on Android.

### 2.2 Screen capture: ReplayKit [Confirmed, with device risks]
- A **Broadcast Upload Extension** (ReplayKit) can receive video frames of the **whole screen, including other apps**, once the user starts a broadcast from Control Center or our in-app `RPSystemBroadcastPickerView` button. That's what makes Live Mirror possible.
- iOS always shows a red indicator while broadcasting, and the user can stop it at any time. That's the right level of consent and visibility.
- The extension runs while the broadcast is active, even with LINE in the foreground. It's limited to **about 50 MB of memory [Verify on target devices]**, so OCR has to be careful: about 1–2 frames per second, process only frames that changed, scale images down, and use the "fast" setting when needed.
- **Apple Vision OCR supports Japanese** (`VNRecognizeTextRequest`, `ja-JP`, iOS 16+) and runs fully on the device. [Confirmed]
- **Risk [Unknown]:** an app can detect screen capture (`UIScreen.isCaptured` / `sceneCaptureState`) and hide its content. We don't know whether LINE hides chats during recording. **This is the single biggest risk in the project.** You can test it today in about a minute (§7).
- In-app ReplayKit recording (`RPScreenRecorder.startCapture`) records only our own app, so it's no use here.

### 2.3 Background execution [Confirmed]
- iOS apps don't run continuously in the background. Background tasks (`BGAppRefreshTask`, `BGProcessingTask`) are short, scheduled by iOS, and still can't read other apps.
- Only the broadcast extension runs while you use LINE. Translation of captured text therefore happens either in the extension (if memory allows) or the next time you open LINE Mirror. **[Verify]** whether Apple's Translation framework can be used inside the extension at all. Until that's confirmed, the design assumes translation happens in the main app.

### 2.4 Share extension [Confirmed]
- A Share Extension can receive text, images and files that the user shares *to* it. LINE's export file and screenshots both arrive this way.
- Copying a single LINE message and pasting it into our app also works (iOS shows a "pasted from LINE" notice; that's expected).

### 2.5 Custom keyboard [Confirmed]
- A keyboard extension can **insert text into LINE's message field** (`textDocumentProxy.insertText`). That's the best route for outgoing translation.
- It can **only see text in the field you're typing in** (around the cursor). It **can't read the chat history** on screen.
- It needs **"Allow Full Access"** for network access and for reading the shared app group. Without Full Access, it can't call a cloud translator.
- iOS swaps in the system keyboard for password fields, and some apps block custom keyboards. LINE's chat input normally allows them. **[Verify]**
- Memory is tight (tens of MB). On-device translation inside a keyboard is **[Unknown]**. The fallback is: type in the keyboard → open LINE Mirror's composer → copy → paste in LINE.

### 2.6 LINE's official APIs [Confirmed]
- **Messaging API**: only for **LINE Official Accounts (bots)**. A bot sees only messages sent *to the bot* (or in groups it's been invited to). It can't read your personal 1-to-1 or group chats.
- **LINE Login / Social API**: sign-in, profile and friendship status with an official account. No access to messages.
- **LINE Notify** shut down on 31 March 2025, and it could only *send* notifications anyway.
- **There's no supported API for personal account messages.** Priority A ("official integrations") gives us nothing for reading personal chats.
- A bot-relay design (adding a translation bot to group chats) is technically possible but changes the product. Everyone in the group sees the bot, it doesn't work for 1-to-1 chats, messages go to a server, and it would need hosting. It's rejected for v1 because it breaks the ¥0 and privacy goals.

### 2.7 LINE's own export [Verify]
- LINE for iOS has a per-chat option: chat → menu (≡) → Settings → **Export chat history**. It produces a `.txt` file with date headers, then `time<TAB>sender<TAB>message` lines. Multi-line messages are wrapped in quotes. Stickers and photos appear as placeholders such as `[Sticker]` / `[スタンプ]`. The file never says which sender is "you", so the app asks once.
- The format differs slightly by app language and version. The parser is built to tolerate this (§5), but **it was written from the documented format, not from a real file**. One real export from your phone is the next thing needed to confirm it.

### 2.8 Translation [Confirmed]
- **Apple Translation framework** (iOS 18+ for programmatic use): on device, free, supports Japanese ↔ English. Quality is good but it sees only one message at a time, so it's weaker on tone, slang and context.
- **Apple Foundation Models** (iOS 26, Apple Intelligence devices only): an on-device language model that can take conversation context and tone instructions. It's free but only works on newer iPhones. **[Verify]** Japanese quality.
- **Optional cloud LLM** (any OpenAI-compatible endpoint using your own key, kept in the Keychain): the best quality for casual Japanese, keigo, sarcasm and so on. Costs fall on your own key, and messages leave the phone, so it's off by default and clearly labelled.

### 2.9 Rules and policy
- **App Store review:** screen-broadcast apps are allowed. An app that captures *other people's* messages needs a clear privacy explanation. Personal use through TestFlight or Xcode avoids review entirely. **[Unknown]** whether App Review would approve this specific use case.
- **LINE's terms** ban unauthorised access to their service and reverse engineering. OCR of your own screen and LINE's own export feature are not access to LINE's service, but this is not legal advice. The design never talks to LINE's servers.
- The people you chat with haven't agreed to translation. Their messages are processed on your device unless you turn on a cloud provider. That should be explained in onboarding.

---

## 3. Feature matrix

| Feature | Status on iOS | How / why |
|---|---|---|
| Read entire LINE inbox automatically in background | **Impossible** | No API; apps are sandboxed |
| Read LINE notifications | **Impossible** | No notification listener on iOS (possible on Android) |
| Translate LINE messages as they appear, while LINE is open | **Possible** [risk: LINE may hide content during capture] | Broadcast extension + Vision OCR |
| Back-fill history by scrolling in LINE | **Possible** | Same; merged with duplicate detection |
| Import full chat history with exact times and senders | **Possible** [Verify menu still exists] | LINE "Export chat history" → share sheet |
| Import screenshots | **Possible** | Share extension + Vision OCR |
| Exact timestamps for captured messages | **Partial** | OCR sees the time label next to each bubble and the day separators; when no date is visible, the day is inferred and marked "approximate" |
| Sender names in groups | **Partial** | OCR reads the name label above incoming bubbles; display names only, no LINE IDs |
| Profile pictures | **Partial** | Could be cropped from captured frames; v1 uses generated initials avatars |
| Stickers / photos / voice | **Partial** | Shown as placeholders; image text could be read by OCR later |
| Unread counts that match LINE | **Impossible** | We only know what we've captured; we show *our* unread (not yet viewed in LINE Mirror) |
| Know about new messages when LINE is closed | **Impossible** | Needs notification access |
| Inbox, search, chat view, translation cache, history | **Possible** | Entirely our own app |
| Japanese → English with tone and context | **Possible** | On-device (Apple), or better quality with your own LLM key |
| Type English, insert Japanese into LINE's text field | **Possible** [Verify keyboard allowed in LINE] | Custom keyboard extension |
| Send messages through LINE automatically | **Impossible** | No API; you press Send in LINE |
| Open LINE from our app | **Possible** | `line://` URL scheme (opens the app; jumping to a specific personal chat isn't supported) |
| Encrypted local storage | **Possible** | iOS Data Protection (Complete) + SQLite in an app group |

---

## 4. Recommended architecture

```
┌──────────────────────── iPhone ────────────────────────────────────────┐
│                                                                        │
│  LINE app ──(screen frames)──▶ Broadcast Upload Extension              │
│                                  • frame sampler (1–2 fps, diff-gated) │
│                                  • Vision OCR (ja + en)                │
│                                  • ChatScreenParser (core)             │
│                                  • writes snapshots → App Group store  │
│                                                                        │
│  LINE export / screenshot ──share──▶ Share Extension → App Group store │
│                                                                        │
│  LINE Mirror app (SwiftUI)                                             │
│    • Inbox / Conversation / Settings / History                        │
│    • TranscriptMerger (core): dedupe, ordering, gap markers           │
│    • TranslationService (core) → provider:                            │
│         Apple Translation (default, on device)                        │
│         Apple Foundation Models (on device, newer iPhones)            │
│         OpenAI-compatible cloud (optional, your key, opt-in)          │
│    • Translation cache (SQLite)                                       │
│                                                                        │
│  Keyboard Extension: English in → Japanese inserted into LINE's field │
│                                                                        │
│  Storage: SQLite in App Group container, NSFileProtectionComplete,    │
│           keys in Keychain. No server. No account.                    │
└────────────────────────────────────────────────────────────────────────┘
```

- **`LineMirrorCore`**: a Swift package that uses only Foundation, with no Apple-only frameworks. It holds the message model, export parser, screen-layout parser, duplicate/merge engine, language detection, the translation abstraction and the cache. It compiles on Linux too, so it's tested automatically in CI and could be shared with a future macOS app. An Android version would port the same logic to Kotlin, with these tests as the spec.
- **Platform shells** (to be built next): SwiftUI app, broadcast extension, share extension and keyboard extension. They only do things that need iOS (Vision, ReplayKit, Translation, UI).
- **Storage**: SQLite through GRDB or SwiftData in the App Group, so the extensions can write and the app can read. iOS Data Protection encrypts files while the phone is locked. "Delete conversation" removes the messages and their cached translations.
- **No backend.** Nothing to host and nothing to pay for monthly.

### Captured vs inferred, kept visible
Every message records its **source** (export / live capture / screenshot / manual), its **timestamp precision** (exact / approximate / unknown) and its **OCR confidence**. When two captures don't overlap, the app inserts a visible **"messages may be missing here"** marker instead of guessing what's in between. The app never creates messages that weren't captured.

---

## 5. What's implemented now (Phase 3 core, started)

In `line-mirror/core` (Swift package `LineMirrorCore`), tested in CI on Linux:
- Message, conversation and provenance model.
- **LINE export parser**: English and Japanese headers, date lines, 24-hour / 午前午後 / AM-PM times, quoted multi-line messages, system lines, sticker/photo placeholders, and assigning "me" afterwards.
- **Screen parser**: turns Vision OCR lines (text + position) into chat bubbles. It works out left/right direction, uses "既読/Read" receipts as a sign of outgoing messages, links time labels to their bubble, reads day separators (今日 / Yesterday / 11/30(土) …), group sender labels and the chat header title, and drops bubbles cut off at the screen edge.
- **Transcript merger**: exact duplicate removal for exports (a message really sent twice is kept twice), overlap alignment for OCR captures while scrolling up or down (tolerant of small OCR errors), and gap markers.
- **Language detection** (script-based), **translation provider protocol**, **cache**, **translation service** (skips text already in the target language, records whether text left the device), and a context- and tone-aware **LLM prompt builder**.

Not yet built: the iOS app UI, the extensions, Vision/Translation adapters and the database. Those need Xcode and are the next steps.

---

## 6. Cost estimate

**Running cost: ¥0/month** with on-device translation. There's no server, no API and no subscription.

| Item | Cost |
|---|---|
| Xcode, Swift, Vision, Translation, ReplayKit | Free |
| Mac to build the app | Required (any Apple-silicon Mac; you may already have one) |
| Running on your own iPhone through Xcode | Free Apple ID works, but the app expires every 7 days and some capabilities (app groups for extensions) may need the paid program **[Verify]** |
| Apple Developer Program (TestFlight, no 7-day expiry, App Store) | US$99/year (charged in yen in Japan) |
| GitHub Actions CI | Free (public repo) |
| Optional cloud LLM translation | Pay-as-you-go on your own key; short chat messages typically cost well under ¥1 each. Off by default |

**Development effort** (rough, for one developer working with Claude):
Phase 2 design 2–3 days · Phase 3 app + database 1–2 weeks · Phase 4 broadcast and share extensions plus OCR tuning on real screenshots 1–2 weeks (the most uncertain part) · Phase 5 keyboard 1 week · Phase 6 testing 1 week. **About 5–7 weeks** to a solid personal-use TestFlight build.

---

## 7. Implementation plan

**Step 0: two one-minute checks on your iPhone (please do these first):**
1. Control Center → Screen Recording → open a LINE chat for a few seconds → stop. Open the video in Photos: **are the messages visible, or blacked out?** If they're blacked out, Live Mirror is dead and we fall back to export + screenshots.
2. In a LINE chat: ≡ menu → Settings → **Export chat history** (トーク履歴を送信). Does it exist? If it does, send me a short export from a non-sensitive chat (or a made-up one) so the parser can be checked against the real format. **Don't commit real chats to this repository: it's public.**

**Phases:**
1. ✅ Feasibility (this document).
2. Product design: screens, bubble styles, light/dark themes, onboarding copy about what is and isn't captured.
3. Functional prototype: core package (started, in CI) → SwiftUI app (inbox, conversation, settings, history), SQLite store, Apple Translation provider, paste/import flow. Verified by a CI build on a macOS runner and on your phone.
4. Message ingestion: share extension (export + screenshots), then broadcast extension with Vision OCR. Tuned on real screenshots across iPhone sizes, light/dark LINE themes and font sizes.
5. Outgoing: keyboard extension and the composer → copy → open LINE flow.
6. Testing: OCR accuracy set (screenshots with expected transcripts), duplicate/order tests (already in core), memory profiling of the broadcast extension, and permission/denial paths.

**Android later:** a NotificationListener-based capture gives true background mirroring. It reuses the same parsing, merge and translation logic and the same tests.
