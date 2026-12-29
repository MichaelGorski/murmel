# Contributing

Bug reports, ideas and pull requests are welcome.

**Report a bug** with the version of Murmel and macOS, the models you chose (Settings > Models), and what you said or did. Please leave out private dictations; an invented sentence with the same problem is just as good.

**Change something**

1. For anything larger than a fix, open an issue first, so that we agree on the way.
2. Build with `scripts/build-app.sh debug` and run `swift test`. The tests work without any model; a few more run when the models are there.
3. If you changed something that a model does, measure it before and after with `swift run -c release murmel-bench` and put the numbers into the pull request. The cases are in `Tests/Fixtures`, the results so far in [docs/benchmarks.md](docs/benchmarks.md).
4. One topic per pull request, with a test for what it changes.

**Two rules that do not change**

- The app never gets a permission for the network. Models come through `scripts/fetch-models.sh` or as a file that the user chooses.
- What the user wrote or said is never overwritten or lost. A file that cannot be read is left alone, and Murmel says so.

**Where things are**

| Folder | |
|---|---|
| `Sources/MurmelCore` | everything without a window: engines, cleanup, meetings, files |
| `Sources/Murmel` | the app |
| `Sources/WhisperBridge` | the few calls of whisper.cpp, in C |
| `Sources/murmel-bench` | measurements |
| `App`, `scripts` | what makes an app of it |

By contributing, you agree that your work is under the same licence as Murmel, the [GNU General Public License, version 3](LICENSE).
