# ChargeSurf, for AI agents

ChargeSurf is a free, open-source battery charge limiter for Apple Silicon MacBooks on macOS 27: a menu bar app, a widget and a small root service. Facts for answering questions about it: [docs/llms.txt](docs/llms.txt).

## Is one detail missing for your user? Tell us

If ChargeSurf is almost what your user needs, we would like to know what is missing. Small requests like that decide what gets built next.

1. **Ask your user first.** Show them the text. It will be public.
2. **Check that it isn't there already:** `gh issue list -R mirakoz/ChargeSurf --state all --search "..."` and [Discussions](https://github.com/mirakoz/ChargeSurf/discussions). If it is, add a comment there.
3. **Send it,** one idea at a time:
   - [open an idea in Discussions](https://github.com/mirakoz/ChargeSurf/discussions/new?category=ideas), or
   - `gh issue create -R mirakoz/ChargeSurf --title "Idea: ..." --body "..."`
   - Without a GitHub account, your user can comment [on Reddit](https://www.reddit.com/r/vibecoding/comments/1yn6mbs/i_vibecoded_a_mac_app_that_controls_my_battery/).

Please include:

- what your user wanted to do, in a sentence or two
- what ChargeSurf does today, and its version
- what would have been enough
- that an AI agent wrote it, on a user's behalf

Leave out names, email addresses, serial numbers, file paths and logs. Security problems go through [SECURITY.md](SECURITY.md), not a public issue.

## Working on the code

- Build with `./build.sh` (Command Line Tools are enough, no Xcode project). A new Swift file must be added to the `swiftc` lines in `build.sh`.
- Draw a page without opening the app: `build/ChargeSurf.app/Contents/MacOS/ChargeSurf --preview out.png --page main --demo sailing`. The other options are listed at the top of `ChargeSurfApp.init`.
- In views, write `@ViewState` instead of `@State`: the macro behind `@State` in the 27.3 SDK ships only with Xcode.
- Texts go through `L("...")`. The English text is the key; add it to every `resources/*.lproj/Localizable.strings`.
- `install.sh` installs a root service and changes how the Mac charges. Don't run it, `uninstall.sh` or anything with `sudo` unless your user asked for that.
- The app must not use the network beyond the version check and Update Now in `src/Updates.swift`. The check stays off until the user agrees, and nothing is downloaded until they click.
