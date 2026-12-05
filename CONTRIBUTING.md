# Contributing to MediaStream

Thanks for being here. MediaStream is a SwiftUI package for media galleries: slideshow, grid, zoom and pan, video and audio playback.

Small fixes, bug reports, and good questions are all welcome. You do not need to
ask permission to fix a typo or a clear bug.

## Before you start

- For anything bigger than a small fix (a new feature, a behavior change, a big
  refactor), please **open an issue first** so we can agree on the shape before
  you spend your time.
- Look through existing issues and pull requests in case someone is already on it.
- Be kind. This project follows the [Code of Conduct](CODE_OF_CONDUCT.md).
- Found a security problem? Please do not open a public issue. Follow
  [SECURITY.md](SECURITY.md) instead.

## Building and testing

```bash
swift build
swift test
```

The package targets iOS 17, macOS 14 and tvOS 17 and builds with the Swift toolchain on a Mac. CI also builds the `MediaStream` scheme with `xcodebuild` for each platform and runs the tests on macOS, so if you touch platform-specific code, please check the other platforms still build.

## Code style

The repo has no formatter config beyond SwiftLint. Run `swiftlint lint --strict` before you push (`brew install swiftlint` if you do not have it); CI runs it the same way. Follow the surrounding code: match naming and structure of nearby files, keep user-facing text in the string catalog at `Sources/MediaStream/Resources/Localizable.xcstrings`, and avoid adding external dependencies (there are none today).

## Sending a pull request

1. Fork the repository and make a branch from `main`.
2. Keep the change focused. One idea per pull request is much easier to review.
3. Run the checks above and say in the description what you ran.
4. Describe what changed and why, and link the issue if there is one.

I read every pull request. I may ask for changes, and I may sometimes say no to
something that is good but does not fit; I will always tell you why.

## License of your contributions

MediaStream is released under the terms in [LICENSE](LICENSE). By opening a pull request you
agree that your contribution is licensed under those same terms. There is no CLA
and no sign-off requirement.

## Reporting bugs

Open an issue and include:

- what you expected, and what happened instead
- the smallest steps that reproduce it
- version or commit, and your OS
- the media type involved (image, GIF, video, audio) and platform, if it matters
- a sample file or URL if you can share one

Thank you for helping make MediaStream better.
