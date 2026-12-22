# Contributing

## Setup

Requires macOS 26.5 or later on Apple Silicon, with Xcode (verified with 26.6
and 27.2; see
[Requirements](https://quangshuynh.github.io/scribekit/getting-started/requirements/)).
Open `ScribeKit.xcodeproj` — there are no package dependencies to resolve.

## Build and test

```bash
xcodebuild -project ScribeKit.xcodeproj -scheme ScribeKit -destination 'platform=macOS' build
xcodebuild -project ScribeKit.xcodeproj -scheme ScribeKit -destination 'platform=macOS' test
```

Run both before opening a pull request. CI builds and runs the same unit
tests, ad-hoc signed, as `build-for-testing` followed by
`test-without-building`; the
[Building](https://quangshuynh.github.io/scribekit/development/building/#continuous-integration)
page has the exact commands, and
[Troubleshooting](https://quangshuynh.github.io/scribekit/development/troubleshooting/)
covers signing and the other common problems.

## Code and documentation

- Follow the rules in [AGENTS.md](AGENTS.md); it is the engineering contract.
- Document non-trivial types, methods and important properties with `///`,
  including parameters, return values and thrown errors.
- Unit tests use Swift Testing. Cover behaviour, not the existence of symbols.
- Avoid new dependencies; explain the need if one is unavoidable.
- Documentation lives under `docs/` and is published from `main`. If you touch
  it, run `mkdocs build --strict` — see `docs/development/documentation.md`.

## Commits and pull requests

- Use short, imperative commit subjects with a `type:` prefix
  (`feat:`, `fix:`, `test:`, `docs:`, `ci:`, `chore:`).
- Keep commits coherent; do not squash unrelated work into one commit.
- Fill in the pull request template, including the transcript/privacy and
  energy sections.
