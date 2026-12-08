# Contributing to CaptureDeck

Contributions are welcome: bug reports, ideas, fixes, features and better documentation.

## Before you start

- **Found a bug?** [Open an issue](https://github.com/jhrahman/CaptureDeck/issues). Say what you did, what you expected and what happened, with your macOS version. Remove anything private from screenshots and recordings first.
- **Planning something big?** Open an issue first, so we can agree on the approach before you spend time on it.

## Making a change

1. Fork the repository and create a branch.
2. Make your change, and add or update tests for it.
3. Run the tests and build the app:

   ```sh
   ./scripts/test.sh
   ./scripts/build-app.sh
   ```

   The video tests encode real files and can stall when run in parallel. Run them one at a time:

   ```sh
   ./scripts/test.sh --no-parallel --filter "Studio|SaveOrder|RecentVideos|Waveform|RecordingEngineTests|RecordingPipelineE2ETests"
   ```

4. Update the [User Guide](USER-GUIDE.md) if people will see the difference.
5. Open a pull request that explains what changed and why.

Keep pull requests focused on one thing. Follow the style of the code around your change, and avoid adding third-party packages without discussing it first.

## Contribution terms

Please read these before you contribute. CaptureDeck is free to use, change and share, but only the author, Jahidur Rahman, may sell it or allow others to sell it. See the [LICENSE](LICENSE).

By submitting a contribution (code, documentation, artwork or anything else) to this project, you agree that:

1. **It is yours to give.** You wrote it, or you have the right to submit it under these terms. If your employer or anyone else owns rights in it, you have their permission. If it includes other people's work, you say so and name its license.
2. **You keep your copyright.** These terms do not transfer ownership of your contribution.
3. **Everyone gets it under the project's license.** Your contribution may be distributed under the [LICENSE](LICENSE) of this project: Apache License 2.0 with the Commons Clause. The terms below are a separate agreement with the author, as section 5 of that license allows for.
4. **The author gets broader rights.** You grant Jahidur Rahman a perpetual, worldwide, non-exclusive, irrevocable, royalty-free, fully paid-up license to use, copy, modify, publish, distribute, sublicense, relicense and sell your contribution, on its own or as part of CaptureDeck or another product, under any terms, and to allow others to do the same.
5. **Patents.** You grant Jahidur Rahman and everyone who receives CaptureDeck a perpetual, worldwide, royalty-free, irrevocable license under any patent claims you can license that your contribution would otherwise infringe, to make, use and distribute it as part of CaptureDeck. For recipients other than Jahidur Rahman, this follows the limits of the project's license, including the condition on selling.
6. **No payment and no warranty.** You do not expect payment, and you provide your contribution as it is, without warranty.

The pull request form asks you to confirm that you agree. If you do not agree, please open an issue to share your idea and do not submit the work itself.

## Screenshots in the docs

The pictures in the README, [Features](Features.md) and the User Guide are drawn by the app itself, on made-up data, so they never go out of date or show anything real. To redraw them:

```sh
README_SHOTS_DIR=docs/images ./scripts/test.sh --filter ReadmeShots
```

Look at the pictures before you commit them. Tests that drive the real editor with mouse and key events (`ToolDriver` in `Tests/EditorUITests`) are the way to check a new tool.
