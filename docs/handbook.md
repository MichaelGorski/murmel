# Handbook

Everything that Murmel does, in the order in which you meet it. [Back to the overview](../README.md)

## Dictate

- Hold **fn**, speak, release. The cleaned text appears at the cursor.
- Tap fn (once or twice), or press fn and Space, to speak hands-free; tap again to finish. The bar at the edge of the screen pauses, cancels and finishes. It also ends after a minute of silence.
- **Esc** cancels. "Undo" on the bar brings the text back, and Home keeps cancelled and failed dictations for "Recover" and "Try Again".
- Say "neue Zeile", "new paragraph", "Komma", "erstens … zweitens …". After a short pause, "press enter" or "Enter drücken" sends the message.
- If you switch to another app before the text is ready, it is only copied. Press ⌘V where you want it.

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

## Models

Settings > Models says which model does what.

| Speech | Words wrong, German / English | On the disk |
|---|---:|---:|
| **Cohere Nano** (default for dictation and live captions) | 3.5 / 4.1 % | 0.8 GB |
| **Cohere Large** (default for final transcripts) | 3.2 / 2.9 % | 8.4 GB |
| TinyASR | 8.4 / 8.7 % | 80 MB |

TinyASR is the fastest, and the only one that follows when you change between German and English in one dictation. A final transcript needs the time of every word, which Cohere Nano does not give.

| Text | |
|---|---|
| **Cleanup** | OpenWhispr Text Edit 2B, trained for exactly this |
| **Writing** | Qwen3.5 9B, for summaries, transforms and questions |

**Your own models.** "Choose File…" takes two kinds of file, tries them out and keeps a copy:

- **Speech:** any Whisper model in the ggml format of [whisper.cpp](https://huggingface.co/ggerganov/whisper.cpp/tree/main), such as `ggml-large-v3-turbo-q5_0.bin`. This is also the way to languages other than German and English. It can write dictations and final transcripts.
- **Text:** any chat model in the GGUF format, for the cleanup or for writing. Take an "instruct" model that answers without thinking first, with 3B or more for the cleanup and 8B or more for summaries.

When you remove a model, Murmel deletes only its copy, and whatever used it returns to the model of the app.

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
