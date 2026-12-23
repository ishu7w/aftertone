# Contributing to Aftertone

For a bug or feature idea, [open an issue](https://github.com/ishu7w/aftertone/issues/new/choose). Keep public reports free of personal playback details, private notes, tokens and local file paths.

## Local development

Use a Mac with recent Xcode Command Line Tools. Create a branch from `main` in your fork. Keep each pull request focused on one change.

```sh
./scripts/build.sh --debug
open .build/Aftertone.app
bash scripts/check-media.sh
```

Run in a logged-in macOS session. The tests use AppKit, offline provider responses and synthetic audio. For packaging changes, run `bash scripts/package.sh --local`. The generated app, symbols, ZIP and disk image stay in `.build/`.

## Pull requests

- Explain the user-visible change and link any related issue.
- Include a regression check where practical. For a UI change, include before and after images with fictional data.
- List the checks you ran, macOS version and CPU architecture. Mention any untested hardware or permissions.
- Preserve existing preferences and imported lyrics. Document new access requests or network destinations in [PRIVACY.md](PRIVACY.md).
- Keep signing credentials, compiled apps and private test data out of commits.
