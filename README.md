<p align="center">
  <img src="docs/images/icon.png" width="128" alt="">
</p>
<h1 align="center">Murmel</h1>
<p align="center">
  <b>Speak instead of type, and never take meeting notes again.</b><br>
  Free, open source, and unable to go online: everything you say stays on your Mac.
</p>
<p align="center">
  <a href="https://michaelgorski.github.io/murmel/">Website</a> ·
  <a href="#install">Install</a> ·
  <a href="docs/handbook.md">Handbook</a> ·
  <a href="docs/benchmarks.md">Benchmarks</a>
</p>
<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-GPL--3.0-0966a0" alt="GPL 3.0 licence"></a>
  <img src="https://img.shields.io/badge/macOS-27-0966a0" alt="macOS 27">
  <img src="https://img.shields.io/badge/Apple%20silicon-native%20Swift-0966a0" alt="Apple silicon, native Swift">
  <img src="https://img.shields.io/badge/network-blocked%20by%20macOS-0966a0" alt="Network: blocked by macOS">
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/home-dark.webp">
  <img src="docs/images/home.webp" alt="The main window of Murmel with dictations, notes and meetings of the day">
</picture>

## What it does

**Dictate in any app.** Hold <kbd>fn</kbd>, speak, let go. The text appears at the cursor, without the "um" and with what you meant in the end:

> *"Um, so, can we move the agency meeting to Tuesday, uh no wait, Thursday at 3 PM? And, um, please bring the invoice."*
>
> **Can we move the agency meeting to Thursday at 3 PM? And please bring the invoice.**

**Take notes in meetings.** Murmel hears both sides of a call, without a bot in the meeting. Afterwards you get the transcript with the voices told apart, and a summary with decisions, tasks and open questions. Every point links to the place where it was said.

**Rewrite what you wrote.** Select text and press a key to polish, shorten or translate it, or say what should happen to it.

**Ask your own words.** Search or ask one meeting, a project or everything. Answers name their sources.

Notes by voice, a dictionary for names, snippets, a tone for each app and more are in the [handbook](docs/handbook.md).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/meeting-dark.webp">
  <img src="docs/images/meeting.webp" alt="A meeting with summary, decisions, tasks and the conversation beside it">
</picture>

## Private, and you can check it

You do not have to trust a privacy policy. Murmel runs in the App Sandbox without the permission for the network, so macOS refuses every connection it might try. There is no account, no telemetry, no update check and no server.

```console
$ codesign -d --entitlements - dist/Murmel.app    # no com.apple.security.network.*
$ scripts/verify-offline.sh                       # tries to connect, and dictates a sentence
ok   sandbox: on
ok   network, internet: Operation not permitted
ok   network, this Mac: Operation not permitted
ok   models: Cohere Nano ready after 0.588110583 seconds
ok   dictation: 0.32706475 seconds Können wir das Treffen auf Dienstag legen? Nein, warte, auf Donnerstag um 15 Uhr.
     -> Können wir das Treffen auf Donnerstag um 15 Uhr legen?
```

Everything you say or write is a plain file in `~/Documents/Murmel` that you can open, copy, back up and delete.

## How it compares

| | Murmel | [Wispr Flow](https://wisprflow.ai) | [OpenWhispr](https://github.com/OpenWhispr/openwhispr) |
|---|---|---|---|
| Your voice is turned into text | on your Mac, always | [in the cloud](https://wisprflow.ai/data-controls) | on your computer or in the cloud, as you choose |
| Can go online | no, macOS blocks it | yes | yes |
| Account | there is none | needed | optional, for sync and cloud |
| Price | free, without a paid plan | [free up to a weekly limit, then $15 a month](https://wisprflow.ai/pricing) | free on the device, [cloud plans from $8 a month](https://openwhispr.com/pricing) |
| Source code | open, and it stays open (GPL 3.0) | not published | open (MIT) |
| Your own model files | Whisper (ggml) and GGUF | not offered | not documented; a list of models, or your own server |
| Meeting notes | yes, on your Mac | yes | yes, on your computer or in the cloud |
| Runs on | Mac only | Mac, Windows, iPhone, Android and more | Mac, Windows, Linux, iPhone, Android |
| Built with | Swift and SwiftUI | not stated | Electron |

From the public pages of both products, read on 29 December 2026. If something has changed, please open an issue. If you need Windows or a phone, take one of the other two; Murmel is for people who want one Mac app that keeps everything to itself.

## Install

You need a Mac with Apple silicon, macOS 27, Xcode 27, and [uv](https://docs.astral.sh/uv/) for the download of the models (`brew install uv`).

```sh
git clone https://github.com/MichaelGorski/murmel.git
cd murmel
scripts/fetch-models.sh dictation     # 2.1 GB; "meetings" 8.1 GB, "all" 16.5 GB
scripts/build-app.sh
cp -R dist/Murmel.app /Applications/
open /Applications/Murmel.app
```

The app leads you through the permissions for the microphone, the dictation key and inserting text. The very first start takes up to a minute, while macOS prepares the models; after that Murmel is ready in a second.

| `fetch-models.sh` | Download | What works |
|---|---:|---|
| `dictation` | 2.1 GB | dictation with cleanup, dictionary, snippets, notes |
| `meetings` | 8.1 GB | also meetings, summaries, transforms and questions |
| `all` | 16.5 GB | also the most accurate transcripts of meetings |

Murmel was built and measured on a Mac with 36 GB of memory. The writing model takes about 6 GB while it works and leaves the memory afterwards. With less than 16 GB, choose a smaller one in the settings.

## Models, also your own

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/models-dark.webp">
  <img src="docs/images/models.webp" width="760" alt="Settings with a model for each task and the models that the user added">
</picture>

| Speech model | Words wrong, German / English | Size |
|---|---:|---:|
| **Cohere Nano**, for dictation | 3.5 / 4.1 % | 0.8 GB |
| **Cohere Large**, for transcripts of meetings | 3.2 / 2.9 % | 8.4 GB |
| TinyASR, the fastest | 8.4 / 8.7 % | 80 MB |
| Whisper large-v3-turbo q5, as an example of your own | 4.2 / 4.1 % | 0.6 GB |

Measured on an M3 Max with 80 recordings of real speakers; how, and the numbers for everything else, is in [docs/benchmarks.md](docs/benchmarks.md).

In Settings > Models, "Choose File…" adds

- any **Whisper** model in the ggml format, for dictation and meetings, and for languages other than German and English,
- any **GGUF** chat model, for the cleanup or for summaries, transforms and questions.

Murmel tries a file out before it keeps it. There is no store and no list to be on.

## Languages

The built-in models are chosen and measured for **German and English**. For another language, add a Whisper model, and a chat model that knows the language. The app itself is in English.

## Build and test

```sh
scripts/build-app.sh debug            # seconds instead of minutes
swift test                            # MURMEL_SNAPSHOTS=<folder> also saves pictures of all windows
swift run -c release murmel-bench     # word errors, cleanup, summaries, questions
```

Without an Apple Development certificate the app works too, but macOS asks for the permissions again after every build. [CONTRIBUTING.md](CONTRIBUTING.md) says where things are and how to take part.

## Licence

Copyright (C) 2026 Michael Sathya Gorski

Murmel is free software under the [GNU General Public License, version 3](LICENSE), without any warranty. In short: use it for whatever you like, at home and at work, change it and pass it on. If you pass on Murmel or something made from it, you do so under the same licence and with the source, so that it stays free for the next person too.

The models and libraries have their own licences, listed in [THIRD-PARTY.md](THIRD-PARTY.md).

Murmel is an independent project. Wispr Flow and OpenWhispr are names of their owners, who have nothing to do with it. "Murmel" is the German word for a marble, and "murmeln" means to murmur.
