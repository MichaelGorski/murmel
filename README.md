# Murmel

Private dictation, meeting notes and notes for this Mac, in German and English. Everything runs locally: the app has no network permission, so macOS blocks every connection it might try.

## Dictate

- Hold **fn**, speak, release. The cleaned text appears at the cursor.
- Tap fn (once or twice), or press fn and Space, to speak hands-free; tap again to finish. The bar at the edge of the screen pauses, cancels and finishes. It also ends after a minute of silence.
- **Esc** cancels. "Undo" on the bar brings the text back, and Home keeps cancelled and failed dictations for "Recover" and "Try Again".
- Say "neue Zeile", "new paragraph", "Komma", "erstens … zweitens …". After a short pause, "press enter" or "Enter drücken" sends the message.
- If you switch to another app before the text is ready, it is only copied. Press ⌘V where you want it.

Settings > Dictation chooses the speech model, Settings > Meetings the one for the final transcript:

| Model | Words wrong, German / English | On the disk |
|---|---:|---:|
| **Cohere Nano** (default for dictation and live captions) | 3.5 / 4.1 % | 0.8 GB |
| **Cohere Large** (default for final transcripts) | 3.2 / 2.9 % | 8.4 GB |
| TinyASR | 8.4 / 8.7 % | 80 MB |

TinyASR is the fastest, and the only one that follows when you change between German and English in one dictation.

While Murmel runs, fn no longer opens the emoji window of macOS (⌃⌘Space still does). fn with an arrow or another key works as before: another key within the first second cancels the dictation. Settings > Shortcuts offers other keys, such as right Option.

| Keys | |
|---|---|
| ⌃⌥D | dictate hands-free |
| ⌃⌥E | hold and say what should happen to the selected text; without a selection, Murmel writes something new |
| ⌃⌥1 to ⌃⌥5 | transforms: Polish, Prompt, Shorten, List, Translate |
| ⌃⌥O | what the last transform changed |
| ⌃⌥V, ⌃⌥C | insert or copy the last dictation again |
| ⌃⌥N | speak a note, again to finish |
| ⌃⌥M | start or finish a meeting |

## Your language

- **Dictionary:** names and terms, with the wrong spelling if there is one. Import from CSV. Names you correct in the list on Home are learned.
- **Snippets:** a few spoken words stand for a longer text, with formatting and links.
- **Style:** a tone for messages, work, mail and everything else, own rules, and how much the cleanup may change.
- **Transforms:** rewrite selected text in any app. ⌘Z brings the old text back. Own ones are one sentence long.

## Notes

- ⌃⌥N, or the note on the bar, opens a note and listens at once. The words go into that note, whatever app is in front by then. **Esc** stops listening, and the note is there to be typed.
- **Speak** at the bottom of every note adds to it: a new paragraph at the end, or a few words at the cursor.
- Headings, lists, to-dos and pictures, in the main window or in one of their own that floats above everything. Earlier versions stay. A note without a word goes when it is closed.

## Meetings

- When an app or browser starts a call, Murmel offers to take notes. It never records by itself. Ask the others first; "Copy Question" puts a German and English sentence on the clipboard.
- With permission for the calendar, Home shows the next meeting and Murmel takes over title and attendees.
- Write your own notes and add pictures while the conversation appears beside them. The summary pays special attention to your notes.
- Afterwards Murmel writes the final transcript, tells the voices apart and summarises decisions, tasks and open questions. Every point links to its place in the conversation. Orange hints mark numbers and dates that nobody said there. Summary, names and single lines can be corrected.
- A name with a question mark is a guess. Click it to confirm or change it; Murmel then recognises the voice next time.
- Sound and video files become meetings too: Import on the page Meetings, or drop them on a project.

## Find, sort, ask

- **Home** shows everything by day. **Search** (⌘F) covers dictations, notes, summaries and conversations.
- **Projects:** drag entries onto a project in the sidebar, or drop screenshots, sound files and documents from the Finder or a web page. An entry is in one project at most.
- **Ask** one meeting, a project or everything. Answers name their sources; if there is none, Murmel says so.
- **Insights:** words, speed, streak, apps, meeting time by project and person.
- **Copy:** the button at the top copies the whole text. The pointer over a paragraph or a heading shows a button for just that part.

## Files

Everything is in `~/Documents/Murmel` as plain files:

| Path | Content |
|---|---|
| `dictations.jsonl` | every dictation, as heard and as inserted; a later line with the same date replaces the earlier one |
| `Dictations/<date>.m4a` | the sound of the last two weeks (Settings > Data and Privacy) |
| `dictionary.txt` | your spellings: `word`, or `wrong -> right` |
| `snippets.json`, `styles.json`, `transforms.json`, `shortcuts.json` | what those pages show |
| `questions.json` | your last questions and the answers |
| `Meetings/<date> <title>/` | notes, transcript, every version of the summary, `Pictures/`, `audio.m4a` |
| `Notes/<date>.rtfd` | one note, opens in TextEdit; earlier versions are in the hidden folder `Notes/.versions` |
| `Projects/<name>/` | the files of a project; `project.json` lists its entries |
| `voices.json` | voice prints of the people you named |

A file that cannot be read is never overwritten; Murmel says which one it is.

## Build

```sh
scripts/fetch-models.sh     # once; the only step that uses the network
scripts/build-app.sh        # dist/Murmel.app; "debug" builds in seconds
swift test                  # MURMEL_SNAPSHOTS=<folder> also saves pictures of the windows
scripts/verify-offline.sh   # proves that connections fail while the models work; --meeting <sound file> checks a whole meeting
```

To install, quit Murmel and copy `dist/Murmel.app` to `/Applications`. The permissions stay, because the signature stays the same.

TinyASR is a Rust library. It is built already (`Vendor/TinyASR.xcframework`, Apache License 2.0); only for another version run `scripts/build-tinyasr.sh`, which needs Rust.

Measurements are in [docs/benchmarks.md](docs/benchmarks.md), the design and its reasons in [docs/plans/2026-12-25-murmel.md](docs/plans/2026-12-25-murmel.md) and [docs/plans/2026-12-25-flow.md](docs/plans/2026-12-25-flow.md).
