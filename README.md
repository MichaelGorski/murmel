# Murmel

Private dictation and meeting notes for this Mac, in German and English. Everything runs locally: the app has no network permission, so macOS blocks every connection it might try.

## Dictate

- Hold the **right Option key**, speak, release. The cleaned text appears at the cursor.
- Tap the key once to speak hands-free, tap again to finish. It also ends after a minute of silence.
- **Esc** cancels.
- Names and terms go into the dictionary (Settings > Edit Dictionary…), one per line.
- If you switch to another app before the text is ready, it is only copied. Press ⌘V where you want it.

Right Option still types `@`, `€` and brackets on the German keyboard: another key within the first second cancels the dictation.

## Meetings

- When an app or browser starts a call, Murmel offers to take notes. It never records by itself. Ask the others first; "Copy Question" puts a German and English sentence on the clipboard.
- For a meeting in a room, choose Start Meeting in the menu.
- Write your own notes while the conversation appears beside them. The summary pays special attention to your notes.
- Afterwards Murmel writes the final transcript, tells the voices apart and summarises decisions, tasks and open questions. Every point links to its place in the conversation. Orange hints mark numbers and dates that nobody said there.
- A name with a question mark is a guess. Click it to confirm or change it; Murmel then recognises the voice next time.

## Find and sort

- **Home** shows everything by day. **Search** covers dictations, notes, summaries and conversations.
- **Projects:** drag meetings and dictations onto a project in the sidebar, or drop screenshots, sound files and other documents from the Finder or a web page. Dropping on New Project makes one. An entry is in one project at most.
- **Copy:** the button at the top copies the whole text. The pointer over a paragraph or a heading shows a button for just that part. Entries can also be dragged into another app as text.

## Files

Everything is in `~/Documents/Murmel` as plain files:

| Path | Content |
|---|---|
| `dictations.jsonl` | every dictation, as heard and as inserted |
| `dictionary.txt` | your spellings |
| `Meetings/<date> <title>/` | notes, transcript, every version of the summary, `audio.m4a` |
| `Projects/<name>/` | the files of a project; `project.json` lists its entries |
| `voices.json` | voice prints of the people you named |
| `Rescued/` | recordings that could not be transcribed |

The settings switch the sound of meetings off (Keep the sound).

## Build

```sh
scripts/fetch-models.sh     # once; the only step that uses the network
scripts/build-app.sh        # dist/Murmel.app; "debug" builds in seconds
swift test                  # MURMEL_SNAPSHOTS=<folder> also saves pictures of the windows
scripts/verify-offline.sh   # proves that connections fail while the models work; --meeting <sound file> checks a whole meeting
```

To install, quit Murmel and copy `dist/Murmel.app` to `/Applications`. The permissions stay, because the signature stays the same.

Measurements are in [docs/benchmarks.md](docs/benchmarks.md), the design and its reasons in [docs/plans/2026-12-25-murmel.md](docs/plans/2026-12-25-murmel.md).
