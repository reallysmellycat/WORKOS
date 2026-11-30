# LINE Mirror

A translated companion to LINE for iPhone: read your LINE conversations in
English (Japanese → English), and write replies in English that get inserted
into LINE as Japanese.

This folder is a separate project from Work OS. It shares the repository only.

- **Start here:** [`docs/FEASIBILITY.md`](docs/FEASIBILITY.md) explains what
  iOS allows, what it doesn't, the architecture, costs and the plan.
- `core/` is the `LineMirrorCore` Swift package: message model, LINE export
  parser, screen (OCR) parser, duplicate/merge engine, translation layer.
  It uses only Foundation, so it is tested automatically on Linux and macOS
  by `.github/workflows/line-mirror-core.yml`.

## Run the tests yourself (needs a Mac with Xcode, or Swift on Linux)

```bash
cd line-mirror/core
swift test
```

## Privacy rule for this repository

This repository is **public**. Never commit real LINE exports, screenshots or
message text. Test fixtures are made-up conversations.
