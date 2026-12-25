# Lipi Terminal

<img src="Resources/lipi/logo.png" width="128" height="128" alt="Lipi Terminal logo">

Lipi Terminal is a macOS terminal for reading Malayalam and Hindi in Claude Code
and other command-line tools: letters join and space the way they are written,
not one per cell. It is an experimental fork of [iTerm2](https://iterm2.com),
tested mainly with Claude Code.

![Same Malayalam and Hindi text in Lipi Terminal: natural text disabled at left and enabled at right.](docs/images/lipi-before-after.png)

## Install

On an Apple silicon Mac, paste this line into Terminal:

```bash
curl -fsSL https://github.com/cshintov/lipi-terminal/raw/master/tools/install-lipi.sh | bash
```

It finds the newest release, downloads the ZIP, compares its SHA-256 with the
one GitHub records for that file, puts **Lipi Terminal.app** in Applications
and opens it. A copy already there goes to the Bin. It does not use `sudo`,
does not change Gatekeeper and does not touch iTerm2 or any settings.

A file downloaded this way carries no browser download mark, so macOS does not
show its “Not Opened” warning. The checksum only proves the file is the one
published here, so run the line only if you trust this repository. To read the
script first, open [tools/install-lipi.sh](tools/install-lipi.sh).

### Install by hand

1. Download `Lipi-Terminal-macOS-arm64.zip` from
   [Releases](https://github.com/cshintov/lipi-terminal/releases). The ZIP is for
   Apple silicon Macs. Compare its SHA-256 with the one in the release notes.
2. Unzip it and move **Lipi Terminal.app** to Applications. Leave your existing
   iTerm2 installed.
3. Lipi is ad hoc signed, not Developer ID signed or notarized, so macOS blocks
   the first launch of a copy downloaded with a browser. On macOS 27.3:
   - Open Lipi Terminal once. macOS shows **“Lipi Terminal” Not Opened**. Click
     **Done**, not the highlighted **Move to Bin**.
   - Open **System Settings > Privacy & Security**, scroll down to **Security**
     and click **Open Anyway** beside the Lipi Terminal message.
   - Click **Open Anyway** again in the dialog and enter your Mac password.
   - If no window appears, click the Lipi Terminal icon in the Dock.

   Other macOS versions can differ; see [Apple's per-app Open Anyway instructions](https://support.apple.com/en-us/102445).
   A copy downloaded from the command line, for example with `curl`, carries
   no download mark and opens without this prompt. Only proceed if you trust
   the download. Do not turn off Gatekeeper globally.

## Natural text settings

From Preview 5, all five switches below are on by default; nothing needs to be
switched on. Preview 4 and earlier count columns differently from Claude Code,
which leaves uneven gaps between Malayalam or Hindi words in its replies:
update (see “Column counting” below). Preview 3 starts with natural text on but
wrapping off, which cuts a long Malayalam or Hindi line at the right edge of
the window: update, or set the two wrapping switches to Yes. In Preview 2 and
earlier the four natural-text switches start off.

To change one, open **Settings > Advanced** and type `natural` in the search
box for **Experimental natural Malayalam rows**, **Experimental natural Hindi
rows** and **Experimental visual wrapping for natural rows**, or type
`paragraph` for **Malayalam Paragraph Flow**, or `count columns` for
**Natural rows: count columns the standard Unicode way**. Set it to **Yes** or **No**, then
open a new window or tab. The search box matches these descriptions, not the
setting names in the table below; the names are for the command line.

From Preview 5, a line that mixes Malayalam and Hindi is drawn naturally with
either script switch on. In Preview 4 and earlier it needs both: with only one
on, that line can draw worse than with both off.

Natural text is wider than the terminal cells it occupies, so a row that fills
the window in cells is wider than the window when drawn. Visual wrapping folds
that row at a word boundary; without it the end of the row is not shown.
Paragraph joining then reflows the short leftovers when a program such as
Claude Code has already broken a paragraph into rows itself.

| Setting | Default | Purpose |
| --- | --- | --- |
| `MalayalamNaturalRows` | On | Natural Malayalam text and native caret geometry. |
| `HindiNaturalRows` | On | Independent switch for natural Devanagari text. |
| `HindiNaturalRowsFont` | `DevanagariSangamMN` | Hindi-only font override. Empty means Automatic; an unavailable font uses the existing fallback. |
| `MalayalamVisualWrap` | On | Experimental visual wrapping of natural rows wider than the window, including enabled Hindi rows. |
| `MalayalamParagraphFlow` | On | Heuristic joining of likely client-painted prose continuations. Needs visual wrapping. |
| `NaturalRowsStandardColumns` | On (from Preview 5) | Give each spacing vowel sign of an enabled script a column of its own, as Claude Code and most tools count. Applies to new sessions. |

### Column counting

A program that draws in the terminal places text by counting columns, and the
terminal has to count the same way. For the spacing vowel signs of Malayalam
and Devanagari, such as U+0D3E and U+093E, programs do not agree: some give the
sign a column of its own and some give it none.

Claude Code (2.1.326 and later), vim and most tools give it one column, and
place each word at the column they counted. A terminal that gives the sign no
column then shows every word in its place but with a gap after it, one column
wide for each such sign in the word, so the gaps between words are uneven. That
is what Preview 4 and earlier show in Claude Code replies. With
`NaturalRowsStandardColumns` on, Lipi counts one column as well and the words
sit one space apart.

A program that gives the sign no column, such as zsh line editing in our
checks, can then drift while you edit Malayalam or Hindi at its prompt. One
setting cannot fit both kinds at once; set `NaturalRowsStandardColumns` to No
if you mostly type these scripts at a shell prompt. tmux counts on its own as
well, so a program inside tmux adds a third count that Lipi cannot correct.

Natural rows use the **legacy renderer**, not Metal, in every window while
either switch is on. Set both switches to No to get Metal back. The Hindi font override
keeps the profile's point size and does not change its ASCII or Malayalam font.
Malayalam works without a font change: macOS falls back to a system Malayalam
font. For a face of your choice, set a Malayalam-capable non-ASCII font in the
profile.
Fonts can change wrapping and caret geometry, so compare actual text before
adopting a different face. The exact-cell inspection strip is a separate,
development-only option and is off by default.

With natural rows and visual wrapping enabled (the default), pointer-only hover reports stay
local to prevent hover-triggered viewport jumps. Click, drag and wheel reports
remain enabled. Turning visual wrapping off restores normal hover reporting.

### Change settings from the command line

Lipi stores its settings under the name `lipi-terminal`, not under its bundle
identifier. Quit Lipi, run the line for the switch you want to change, then
open it again. Use `true` to switch one on (the first two are needed in
Preview 2, the next two in Preview 2 and 3; the last exists from Preview 5)
and `false` to switch it off:

```bash
defaults write lipi-terminal MalayalamNaturalRows -bool true
defaults write lipi-terminal HindiNaturalRows -bool true
defaults write lipi-terminal MalayalamVisualWrap -bool true
defaults write lipi-terminal MalayalamParagraphFlow -bool true
defaults write lipi-terminal NaturalRowsStandardColumns -bool true
```

A coding agent can install Lipi from this page with the install line at the
top. For Preview 2 or 3 it also runs the lines above.

Some setting and class names retain “Malayalam” for compatibility even where
Hindi uses the same path. The two script switches remain independent. Enabling
natural rows affects supported attached-mark cell ownership for newly received
text; changing a font cannot recover text already overwritten by an earlier
client redraw.

## What has been checked

Integrated native tests exercise parser cells, captured positional terminal
updates, natural shaping, wrapping, selection/copy, font fallback and changes,
scrolling, and client mouse-report routing. Claude Code has been used for live
checks and captured-output replay. Tests and offscreen images are evidence for
those cases, not a guarantee for every reply or client version.

Codex/tmux rendering is **not yet optimal**: unwanted gaps and broken words have
been reported and remain a known compatibility issue. Claude Code results do
not establish Codex support.

## Known limits

- Unsupported row content or screen layouts may fall back to the ordinary grid.
- Natural rows can slow down long output and large selections.
- With natural rows and visual wrapping on, apps do not receive hover-only
  pointer reports. This avoids a view jump whose underlying cause is still
  under investigation.
- Paragraph joining is intentionally conservative. It must preserve headings,
  blank lines, list boundaries and original source coordinates.
- Natural wrapping changes presentation, not the coordinates a terminal client
  sends. Full-screen applications can impose incompatible layout assumptions.
- Responsive Unicode box tables have bounded coverage, not universal TUI support.
- Local text selection uses native cluster edges. Client mouse reports and
  keyboard movement still need exact logical cells. Successful protocol replay
  alone is not physical mouse or trackpad acceptance.
- Some redraw artifacts remain under investigation; clean replays do not
  establish every live redraw.
- No universal Unicode, arbitrary-font, accessibility or no-lag claim is made.

## Build and isolation

Use the fork-specific entry point with full Xcode, a clean committed checkout
and the project's dependencies already prepared. The builder exports exact HEAD,
not uncommitted edits. The output must be a new or empty directory outside the
checkout. Supply an existing Xcode SourcePackages directory with workspace state
and clean checkouts at the exact Package.resolved revisions. For example, using
prepared sibling directories:

```bash
tools/build-lipi.sh \
  --output ../lipi-output \
  --source-packages ../existing-source-packages-cache
```

The result is `../lipi-output/Lipi Terminal.app`. Use `--developer-dir` to select an
Xcode Developer directory for this build without changing global selection.
The script does not install prerequisites or download dependencies. Use populated
pinned submodules. If absent, provide existing pinned checkouts through
`--noise-source` and `--shell-integration-source`. These are source inputs, not
download locations. Upstream dependency/setup documentation remains in the
repository; review it before allowing installations or privileged changes.

The builder exports the committed source and privately copies the package cache
into the output directory. It validates pinned revisions before building an
unsigned, host-architecture Development app with optimization and assertions.
The output also contains `build.log`, `build-receipt.json` and `app-manifest.json`.
It does not install or launch the app, fetch dependencies, use signing credentials,
or write global settings. That is a build-script boundary, not a claim that the
running terminal has no network features or shared services. The Lipi package
uses its own app icon; upstream app-icon artwork is not used for the Lipi icon.

Lipi uses the separate bundle identifier `io.github.cshintov.lipi-terminal` and
its own preferences identity. The Lipi package removes the upstream automatic
update feed and key; there is no Lipi update service. Internal executable and
helper names may still say iTerm2. Do not replace a working iTerm2 app, import its
preferences over an existing setup, or infer complete isolation of every
upstream service from the different app name.

### Upstream network paths

The following upstream product paths remain in the source. App replacement
updates and upstream crash submission are disabled in a Lipi build. Other rows
describe the existing feature gates, not features exercised by the build script.

| Feature | Upstream destination | Trigger or Lipi behavior |
| --- | --- | --- |
| App replacement | `iterm2.com/appcasts/*` | Disabled in Lipi, including manual checks; feed/key removed. |
| Crash submission | `iterm2.com/crashreportform.php` | Upstream crash reporting is disabled in Lipi. |
| AI model catalog | `iterm2.com/downloads/ai/manifest.json` | Automatic updates default off and require AI enablement/consent; manual catalog update exists. This is model data, not app replacement. |
| Python and uv provisioning | `iterm2.com/downloads/pyenv/{manifest,manifest-new,betamanifest}.json`, `iterm2.com/downloads/uv/manifest.json` | Runtime provisioning and rate-limited/user-requested update checks. Manifests can lead to executable runtime/package downloads. |
| AI and Companion plugins | `iterm2.com/downloads/ai-plugin/iTermAI-1.1.zip`, `iterm2.com/downloads/companion-plugin/iTermCompanion-1.0.zip` | Explicit optional feature installation downloads executable plugins. |
| Nerd Fonts | `iterm2.com/downloads/assets/nerd-fonts-v2.zip` | Explicit font installation asks for download permission. |
| Shell integration | `iterm2.com/shell_integration/v2/install_shell_integration.sh`, `iterm2.com/shell_integration/v2/install_shell_integration_and_utilities.sh` | Explicit download-and-run installation. It can intentionally modify shell integration files and shell startup configuration, not just Lipi preferences. |
| Companion connections | `relay.iterm2.com`, `resolver.iterm2.com/shardmap.json`, `push.iterm2.com`, `push2.iterm2.com` | Companion pairing, connection routing and notifications; separate from the app updater. |
| Browser help/support | `iterm2.com` documentation, bugs, credits, color gallery and feature-help pages | User-opened Help, tips and feature links retain upstream documentation. Report fork-specific defects to this repository. |
| API protocol name | `api.iterm2.com` | A WebSocket subprotocol identifier, not a network destination. |

This is the reviewed source-level upstream product inventory, not a full traffic
audit. User-configured AI providers, browsers, third-party frameworks and
installed plugins can contact other services. Disabling app updates does not
make the running application offline or isolate every optional feature's writes.

Published previews are ad hoc signed builds of the exact source commit named in
each release's notes. They are early previews, not stable releases, and no
clean-clone reproduction of a published ZIP is claimed here.

## Upstream and license

Lipi is based on iTerm2 by George Nachman and its contributors. For general
upstream documentation, see [iTerm2 documentation](https://iterm2.com/documentation.html).
Fork-specific rendering problems should be reported to this repository, not
presented as bugs in an unmodified upstream installation.

The existing [LICENSE](LICENSE) contains GPL version 2, and [COPYING](COPYING)
states GPL version 2 or later. COPYING also notes that Apache 2.0 dependencies
make the combined distribution effectively GPL version 3. These files and
third-party notices are retained. See [NOTICE](NOTICE) for attribution.
