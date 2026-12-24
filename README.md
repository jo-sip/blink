<p align="center">
  <img src="docs/icon.png" width="160" alt="Blink icon">
</p>

<h1 align="center">Blink</h1>

<p align="center">
  <b>A fast, native macOS launcher that also lets you read and reply to iMessages without leaving the keyboard.</b><br>
  Apps · files · open tabs and windows · web history · calculator · clipboard history · Messages · plugins
</p>

<p align="center">
  <a href="https://github.com/jo-sip/blink/actions/workflows/ci.yml"><img src="https://github.com/jo-sip/blink/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-blue" alt="macOS 13+">
  <img src="https://img.shields.io/badge/Swift-5.9%2B-orange" alt="Swift">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT license"></a>
</p>

<p align="center">
  <img src="docs/screenshots/hero.png" width="760" alt="Blink showing a pinned unread message and pinned apps">
</p>

Press <kbd>⌘</kbd> <kbd>Space</kbd>, and Blink is already showing the message you just got. Press <kbd>↩</kbd>, type
your reply, press <kbd>↩</kbd> again, and you're back to work. It also does everything you'd expect from a launcher,
in a ~3 MB native app with no account, no subscription and no network calls unless you ask it to check for updates.

## Features

|  |  |
| --- | --- |
| **💬 Messages, built in** | Unread conversations are pinned at the top for 15 minutes. Reply inline with the last few messages shown, and watch it go *Sending… → Delivered → Read*. Search people by name, nickname or relationship ("brother"). Spam from unknown senders is hidden. |
| **⚡ Instant search** | Fuzzy app search in well under a millisecond, learning what you pick. Folders like Downloads and Desktop, URLs and a calculator. |
| **📁 Files with ⌘F** | <kbd>⌘</kbd><kbd>F</kbd> takes what you typed to your files, newest and best named first. Say the kind too: `invoice pdf`, `zagreb photo`. With nothing typed, it lists what you opened last. |
| **🔎 Searches inside things** | Type words you remember from a screenshot, a copied image, a PDF or a document, and it comes up. Everything is read on your Mac. |
| **🌐 Your web pages** | Pages you've visited and your bookmarks, by title, site or address, from Chrome, Safari, Firefox, Arc, Brave, Edge and more. The site you mean comes first. |
| **🗂️ What's already open** | Finds your open browser tabs and windows, on any desktop, and <kbd>↩</kbd> switches to them instead of opening another. |
| **🧮 Instant answers** | `20% of 80`, `5 km in miles`, `3pm london`, `days until march 3`: the answer appears as you type, and <kbd>↩</kbd> copies it. |
| **🔮 Learns your habits** | Predicts what you want from the letters you type, the time of day, the app you're in and what you picked last. Your likeliest picks are listed before you type anything. |
| **📋 Clipboard history** | <kbd>⌥</kbd><kbd>⌘</kbd><kbd>C</kbd> for everything you've copied: text, files and images. Pastes straight into the app you were in. Passwords are never recorded. |
| **⌨️ Codes** | Type <kbd>m</kbd> <kbd>Tab</kbd> to search Messages, <kbd>v</kbd> for clipboard, <kbd>c</kbd> to Google in Chrome. Add your own web searches. |
| **📌 Pins** | <kbd>⌘</kbd><kbd>P</kbd> pins anything (apps, folders, conversations, clipboard snippets) to the top of the launcher. |
| **🎛️ Actions on every row** | <kbd>⌘</kbd><kbd>K</kbd> lists what a row can do (Open, Show in Finder, Copy Path, Contact Card, …); type to narrow it. Or hit <kbd>⌘</kbd><kbd>1</kbd>–<kbd>9</kbd> straight away. |
| **👀 Quick preview** | <kbd>⌘</kbd><kbd>Y</kbd> shows a file or clipboard entry beside the list, and follows you as you move. |
| **🧩 Plugins** | Any script that prints JSON becomes a search. Speaks **Alfred's Script Filter format**, and imports `.alfredworkflow` files. |
| **🫧 Liquid Glass** | Native AppKit with Apple's Liquid Glass on macOS 26+, a frosted fallback on older versions. Light and dark. |

## Screenshots

<table>
  <tr>
    <td><img src="docs/screenshots/messages.png" alt="Messages scope listing conversations"></td>
    <td><img src="docs/screenshots/reply.png" alt="Replying inline with delivery status"></td>
  </tr>
  <tr>
    <td align="center"><sub><kbd>m</kbd> <kbd>Tab</kbd>: conversations, latest first</sub></td>
    <td align="center"><sub>Reply inline, see when it's delivered</sub></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/clipboard.png" alt="Clipboard history"></td>
    <td><img src="docs/screenshots/search.png" alt="App search with row actions"></td>
  </tr>
  <tr>
    <td align="center"><sub><kbd>⌥</kbd><kbd>⌘</kbd><kbd>C</kbd>: clipboard history</sub></td>
    <td align="center"><sub>Fuzzy app search with row actions</sub></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/calculator.png" alt="Calculator"></td>
    <td><img src="docs/screenshots/settings.png" alt="Settings window"></td>
  </tr>
  <tr>
    <td align="center"><sub>Calculator, ↩ copies the answer</sub></td>
    <td align="center"><sub>Settings: choose what gets searched</sub></td>
  </tr>
</table>

<sub>All screenshots use made-up demo data. Regenerate them with `scripts/screenshots.sh`.</sub>

## Install

### The easy way: one line, no Xcode

Open **Terminal** (⌘Space, type "Terminal") and paste:

```bash
curl -fsSL https://raw.githubusercontent.com/jo-sip/blink/main/scripts/install.sh | sh
```

That's it. Blink appears in your menu bar (⚡) and opens with <kbd>⌘</kbd><kbd>Space</kbd>. Run the same line again any
time to update. The [script](scripts/install.sh) is short and worth a read: it downloads the latest
[release](https://github.com/jo-sip/blink/releases/latest), checks it, moves it to Applications and opens it.

Works on macOS 13 or later, on Apple Silicon and Intel Macs.

<details>
<summary>Prefer to download it yourself?</summary>

1. Download **Blink.zip** from the [latest release](https://github.com/jo-sip/blink/releases/latest) and unzip it.
2. Drag **Blink** into **Applications** and open it.
3. macOS will say it can't check the app for malicious software, because Blink isn't signed with a paid Apple
   developer certificate. Click **Done**, then open **System Settings → Privacy & Security**, scroll down and click
   **Open Anyway** next to Blink. You only do this once.
</details>

<details>
<summary>Build it from source</summary>

You don't need Xcode, only Apple's free command-line tools (a much smaller download). If you've never installed
them, run this once:

```bash
xcode-select --install
```

Then:

```bash
git clone https://github.com/jo-sip/blink.git
cd blink
scripts/build-app.sh --install
```

Use Xcode 26 or later (or its command-line tools) for the Liquid Glass look; older versions build with the frosted style.
</details>

### Make ⌘Space open Blink

<kbd>⌘</kbd><kbd>Space</kbd> belongs to Spotlight until you free it up: open **System Settings → Keyboard → Keyboard
Shortcuts → Spotlight** and untick **Show Spotlight search**. Or pick a different shortcut in Blink's Settings
(<kbd>⌘</kbd><kbd>,</kbd>). Until you do, the ⚡ in the menu bar shows a warning triangle.

Blink starts at login. You can turn that off in Settings → General.

### Permissions

A welcome window walks you through these the first time (later: ⚡ menu → **Welcome and Permissions…**). All of them are
optional, and everything else works without them.

| Permission | Used for |
| --- | --- |
| Full Disk Access | Reading your Messages conversations (`~/Library/Messages/chat.db`), and your browsers' history and bookmarks, read-only |
| Contacts | Showing names and photos instead of phone numbers |
| Automation → Messages | Sending your replies through the Messages app |
| Automation → Chrome, Safari, … | Finding and switching to open tabs (Chrome, Safari, Edge, Brave and Vivaldi) |
| Automation → Finder | Emptying the Trash |
| Accessibility | Pasting clipboard history straight into the app you're in, and finding and switching to open windows |

<details>
<summary>Uninstall</summary>

Quit Blink from the ⚡ menu, delete it from Applications, and optionally remove its settings and data:

```bash
rm -rf ~/.config/blink ~/Library/Application\ Support/Blink ~/Library/Logs/Blink.log
```

Then remove Blink from System Settings → Privacy & Security wherever you granted it access.
</details>

## Using Blink

| Keys | Does |
| --- | --- |
| <kbd>↑</kbd> <kbd>↓</kbd> or the mouse | Move between results |
| <kbd>↩</kbd> | Open, reply, copy or paste: whatever the row does |
| <kbd>⌘</kbd><kbd>↩</kbd> | The row's alternate action (e.g. Show in Finder, open in Messages) |
| <kbd>⌘</kbd><kbd>K</kbd>, <kbd>Tab</kbd> or <kbd>→</kbd> | List the highlighted row's actions; type to narrow them, <kbd>Esc</kbd> or <kbd>←</kbd> to go back |
| <kbd>⌘</kbd><kbd>1</kbd>…<kbd>9</kbd> | Run a row action directly |
| <kbd>⌘</kbd><kbd>F</kbd> | Look for the same words in your files; again, or <kbd>Esc</kbd>, to go back |
| <kbd>⌘</kbd><kbd>Y</kbd> | Preview a file or clipboard entry |
| <kbd>⌘</kbd><kbd>P</kbd> | Pin or unpin the row |
| <kbd>⌘</kbd><kbd>,</kbd> | Settings |
| <kbd>Esc</kbd> | Back out of a preview, reply or scope, then close |

| Type | Gets you |
| --- | --- |
| `saf` | Apps, folders and people, ranked by what you use |
| `codex`, `prefs`, `vpn` | Apps by another name: ChatGPT, System Settings, Tailscale |
| `battery health`, `focus`, `night shift` | The System Settings page, or the item on it |
| `pomodoro` | Your shortcut of that name, run without opening the Shortcuts app |
| `lock`, `sleep`, `screen saver`, `dark mode`, `empty trash` | Does it (emptying the Trash asks first) |
| `quit safari` | Quits an app; `quit` alone lists the ones that are open |
| `12*(3+4)` | A calculator; ↩ copies the result |
| `github.com/you` | Opens the URL |
| `m` <kbd>Tab</kbd>, then a name | Your conversations; ↩ to reply |
| `v` <kbd>Tab</kbd> | Clipboard history |
| `boarding pass lisbon` | Screenshots, copied images and documents with those words in them, when no app or setting fits |
| `github`, `pricing notion`, `flight zagreb` | Pages you've been to and bookmarks; ↩ opens them in your default browser |
| `tabs`, `windows`, `tabs recipe` | Everything that's open, or what matches; ↩ goes there. Open ones also show up in ordinary searches |
| `invoice pdf` <kbd>⌘</kbd><kbd>F</kbd> | All files by name, kind and the words inside, via Spotlight's index |
| `72 f in c`, `15% off 60`, `time in tokyo`, `45 days from now` | The answer; ↩ copies it |
| `g cats`, `c cats`, `yt`, `gh`, `wiki` | Web searches (`c` opens in Chrome) |

All codes are editable in Settings → Codes. Settings → Search is where you choose what gets searched: open tabs and windows, pages you've visited,
bookmarks, System Settings, shortcuts, words inside files and so on.

Aliases are other names for an app. Blink comes with some for common apps; add your own in Settings → Aliases, or
under `appAliases` in `~/.config/blink/config.json`. One alias can point at several apps (`browser` lists them all).

Ranking adapts within a pick or two, and newer habits replace older ones. Codes stay on top, but if you keep choosing
something else after typing one, that goes first instead (the code still works with <kbd>Tab</kbd> or a space).
Settings → General → *Forget…* starts the learning over.

## Plugins

Drop an executable into `~/.config/blink/plugins/`. Its file name becomes its code, so `emoji.sh` answers
`emoji fire`. Blink passes the query as `$1` and shows whatever JSON the script prints:

```json
{"items": [
  {"title": "🔥 fire", "subtitle": "Copy to clipboard", "copy": "🔥"},
  {"title": "Open the docs", "open": "https://example.com", "actions": [{"title": "Copy link", "copy": "https://example.com"}]}
]}
```

Each item can `open` a URL or path, `copy` text or `run` a shell command, and add extra `actions`. Scripts can
also print **Alfred's Script Filter JSON** (`arg`, `valid`, `autocomplete`, `mods`, `icon`), and Settings →
Plugins → *Import Alfred Workflow…* turns `.alfredworkflow` Script Filters into Blink codes. See
[`examples/emoji.sh`](examples/emoji.sh).

## FAQ

<details open>
<summary><b>Why would I use this over Spotlight or Alfred?</b></summary>

**Messages.** Neither Spotlight nor Alfred can show you who has messaged you, or let you read and answer a conversation
from the launcher. With Blink, a new message is the first thing you see when you open it, and replying takes two
keystrokes. You see the last few messages and whether your reply was delivered, and you never switch apps or lose your
place.

**Over Spotlight,** Blink is built for speed rather than searching everything. Results appear as you type, without
the list jumping around, and the apps you use most rise to the top. Searching the web is part of the list rather than
a hidden <kbd>⌘</kbd><kbd>B</kbd>: "Search Google for …" is always there for whatever you typed, `g cats` searches
Google, `c cats` searches in Chrome, and you can add YouTube, GitHub or any site with a search URL. You also get things
Spotlight doesn't do: clipboard history, pins, codes that jump straight into a search, an action menu on every row, and
plugins.

**Over Alfred,** you get the features Alfred charges for in its Powerpack (clipboard history, workflows, custom web
searches, contacts), free and open source, plus the Messages integration Alfred doesn't have. You don't have to give up
your workflows either: Blink reads Alfred's Script Filter format and can import `.alfredworkflow` files.

**And** it's small, native and private. A few MB of Swift, no Electron, no account, no telemetry, nothing sent
anywhere.
</details>

<details>
<summary><b>Is my data private?</b></summary>

Yes. The only thing Blink ever fetches is its own version number and updates, from GitHub, when you choose **Check for
Updates…** or turn on the daily check (off by default). It reads your Messages database read-only and sends replies through
the Messages app. Browser history and bookmarks are read into memory and never written to Blink's own files; what you clear in
the browser is gone from Blink the next time it looks, and private windows are never in there. Open tabs and window titles are
looked up when Blink opens and never saved; Chrome's incognito windows are skipped, but Safari doesn't tell which of its open
windows are private. Everything it stores stays on your Mac in plain files:

- `~/.config/blink/`: settings and plugins
- `~/Library/Application Support/Blink/`: pins, clipboard history (with the words found in copied images), and what you pick (`history.json`: the item, the time, the app
  you were in and the first ten letters typed; never sums, web searches or clipboard entries, and web pages only as a
  scrambled code)
- `~/Library/Logs/Blink.log`: what Blink did (never what you type or message content)

Words in copied images are read on your Mac, and you can turn that off in Settings → Clipboard. Searching inside files can be
turned off in Settings → Files. The words in your files stay in Spotlight's own index; Blink keeps no copy.

Clipboard history skips anything apps mark as private (passwords, one-time codes) and everything copied in password
managers. You can clear it at any time.
</details>

<details>
<summary><b>Does it work with WhatsApp, Signal or Slack?</b></summary>

Not yet. Apple's Messages keeps its conversations in a database on your Mac, which is what makes the integration
possible. Other apps don't expose theirs. A plugin could add one where the app has an API.
</details>

<details>
<summary><b>Can I see typing indicators or send tapbacks?</b></summary>

No. macOS doesn't let other apps see the "typing…" dots or send reactions. Blink shows everything Messages does
store: your message, its status (Sent, Delivered, Read with time, or Not delivered) and new replies as they arrive.
</details>

<details>
<summary><b>⌘Space doesn't open Blink.</b></summary>

Spotlight is probably still using it (the menu bar icon shows a warning triangle). See [Install](#install). The log
(⚡ menu → Open Log) records every hotkey press, which helps tell whether macOS is passing the key to Blink.
</details>

<details>
<summary><b>Why does macOS warn about a downloaded Blink.zip?</b></summary>

Apple asks app makers to sign and "notarise" apps with a paid Developer ID before macOS opens them without a warning.
Blink is a free hobby project and isn't signed that way yet. The one-line installer avoids the warning, because files
fetched with `curl` aren't marked as downloaded from the internet. If you download the zip in a browser, use
**Open Anyway** once (see [Install](#install)). The code is all here if you'd like to check it, or build it yourself.
</details>

<details>
<summary><b>Does Blink update itself?</b></summary>

When you say so. Choose **Check for Updates…** in the ⚡ menu, or turn on the daily check in Settings → General. Running
the install line again works too. Your settings, pins and clipboard history are kept. After an update macOS may ask for
some permissions again.
</details>

## Development

```bash
swift test              # 122 unit tests, a few seconds, no permissions needed
scripts/smoke.sh        # runs the real app: search results, speed, one redraw per keystroke
scripts/screenshots.sh  # regenerates docs/screenshots from demo data
swift scripts/make-icon.swift   # redraws the app icon
```

Tests use made-up contacts and a generated fake Messages database, and run in throwaway folders, so they never touch
your settings or messages. Architecture notes and the contribution checklist are in [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
