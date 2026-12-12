# Post

![A round of mail in Post](assets/screenshot.png)

Post is a small macOS app that delivers your Gmail on a schedule. Once an hour (or every 90 or 120 minutes) it fetches the unread mail in your inbox and lists sender and subject. You read each message right in Post, reply to all, archive it, trash it, open it in Gmail, or keep it unread for later. Between rounds Post is a small posthorn in the menu bar, and nothing else.

## Why

I have a bad email habit. My Gmail tab sits open all day, and I check it far more often than any inbox deserves. The standard advice – do email a few times a day – never stuck, because the tab is always one click away. Post moves my inbox out of reach. It fetches new mail once an hour, shows me who wrote and what about, and the rest of the time it's a small posthorn in the menu bar.

The first versions still sent me to Gmail to read a message or answer it in two lines, and once Gmail was open, so was the habit. Since 0.3 I read and reply inside Post, during the round, and nothing is kept for later. A quick note to someone goes out through New Mail in the posthorn menu. Anything bigger still happens in Gmail.

## How it works

**A round.** Unread inbox mail since the last round, newest first. Mail your Gmail filters move out of the inbox never shows up. Rounds land on a fixed grid from midnight, so every 60 minutes means on the hour.

**Read and reply.** ↵ opens a message in Post. R answers everyone on it, in the same Gmail thread. You write plain text with a little markdown, and Post adds your sign-off.

<p>
  <img src="assets/reader.png" width="49%" alt="Reading a message in Post">
  <img src="assets/reply.png" width="49%" alt="Replying to all in Post">
</p>

**New mail.** Choose New Mail from the posthorn menu, or press ⌘N while Post is in front, for a New mail window with To, Subject and body. As you type, To suggests people from macOS Contacts and everyone you have ever mailed, the ones you mail most and most recently first.

## Install

Post is build-only. There is no download, so you build it on your own Mac as [Build from source](#build-from-source) describes. A copy you build yourself opens without a Gatekeeper warning.

Requirements:

- macOS 15 Sequoia or later, on Apple Silicon or Intel.
- A Gmail or Google Workspace account, and your own Google OAuth client (see Setup). Post has no server, so there is no shared client to sign in through.

## Setup

Post talks to Gmail through the Gmail API, which needs an OAuth client in a Google Cloud project you own.

1. In [Google Cloud Console](https://console.cloud.google.com/), create a project.
2. Enable the **Gmail API** for it.
3. Set up the OAuth consent screen:
   - **Google Workspace:** choose user type **Internal**. Internal apps need no review from Google.
   - **Personal Gmail:** choose **External**, leave it in **Testing**, and add your own address as a test user. Google warns that the app is unverified when you sign in; continue past it, since the app is yours. Google expires sign-ins for apps in Testing after 7 days, so Post will ask you to sign in again once a week.
4. Under Credentials, create an **OAuth client ID** of type **Desktop app** and download its JSON file.
5. Save the file as `~/.config/post/client.json`.
6. Open Post and click **Sign in**. Google's consent screen opens in your browser.

Post asks for one scope, `gmail.modify`. It covers reading mail, sending, marking mail read, archiving, and moving mail to Trash. Post never deletes mail permanently.

Optional:

- **Sign-off.** Put the lines you want under every mail in `~/.config/post/signature.txt`, exactly as they should appear. The composer shows them under your text. Without the file, Post adds nothing. Edits apply to the next mail you open.
- **Other addresses of yours.** Reply all leaves out the account you signed in with. Put any other addresses of yours (a team alias, a newsletter sender) in `~/.config/post/not-me.txt`, one per line. Lines starting with `#` are comments.
- **Contacts.** The first New mail asks for access to Contacts, for address suggestions. Post works without it.
- **Everyone you have mailed.** Post reads the To, Cc and Bcc lines of your Sent mail, never the bodies, and suggests those addresses too. The first scan reads all of Sent once in the background, which takes about an hour for 30,000 messages. After that each round adds what you sent since. Your own addresses (the account and `not-me.txt`) are never suggested.

## Keys

In the list and the reader:

| Key | Action |
|---|---|
| ↵, or click a row | Read the message |
| esc | Back to the list |
| R | Reply all (while reading) |
| Space | Keep it unread in the inbox for later |
| E | Mark read and archive |
| D or ⌫ | Move to Trash (Gmail keeps it 30 days) |
| G | Open the thread in Gmail |
| ↑ / ↓, J / K | Next or previous message |
| ⌘R | Fetch a round early |
| ⌘N | New mail |

Writing:

| Key | Action |
|---|---|
| ⌘↵ | Send |
| ⌘B, ⌘I, ⌘K | Bold, italic, or link around the selection |
| `- ` at the start of a line | Bullet list |
| ↑ / ↓, then ↵ or tab | Pick a suggested address in To or Cc |
| esc | Close; with text typed, press it twice to discard |

Deliver Every in the posthorn menu sets 60, 90 or 120 minutes between rounds. Closing the window keeps what is left of the round and goes back to the menu bar.

## Details

- Each round reads its mail in full, so opening a message never waits on the network.
- Plain-text mail shows with its links clickable. HTML mail shows on a white sheet as the sender made it, with scripts off and remote images blocked, so tracking pixels never load. Links open in your browser.
- Reply all writes to the sender (or Reply-To), To and Cc, minus you and `not-me.txt`. A sent reply marks the original read and leaves it in the inbox.
- With a sign-off, every mail ends with exactly one empty line, then the sign-off. The HTML Post sends sets no font, size or color, so it reads in the recipient's own defaults.
- Sending is instant on screen. If Gmail refuses a message, it comes back in a New mail window with the error and your text.
- Fetching early works, but Post counts it. The top of the window says how many you fetched early for the rest of the day.
- Between rounds Post is a monochrome posthorn in the menu bar, with no Dock icon. The icon never shows time, because a countdown invites checking. A dot means a round is waiting, and the icon dims while Gmail can't be reached. While the dot shows, clicking the posthorn opens the round instead of the menu.
- Click the posthorn for a menu with New Mail, then Open Post, Fetch Now and Sign-in Code, then the next delivery time, Deliver Every and Quit.
- Sign-in Code (⌘L in the window) opens mail from the last 30 minutes whose subject looks like a sign-in: code, verification, sign in, log in, passcode, one-time or magic link. It searches all mail except Sent, Spam and Trash, and shows nothing else.
- The New mail window floats above other windows, so it can't get lost behind them. New Mail in the menu brings an open draft back to the front.
- On a crowded menu bar, macOS may tuck a new icon behind its « overflow. ⌘-drag the posthorn out to keep it in view.
- Each launch centers the window.
- When a round brings mail, the window opens without taking keyboard focus, so typing in another app can't trash anything.
- A round looks 10 minutes past the previous one, because Gmail's search can lag a few seconds behind delivery. Mail the previous round already listed is skipped.

## Privacy

Post talks only to Google. There is no server and no analytics. Your refresh token lives in the macOS Keychain. Post's state, including the senders and subjects of the round on screen, lives in `~/.config/post/state.json`. The addresses and names you have mailed, with a count and date for each, live in `~/.config/post/recipients.json`, readable only by you. Message bodies and your contacts stay in memory and never touch disk.

## Build from source

Needs the Xcode command-line tools (`xcode-select --install`) with Swift 6.

```sh
git clone https://github.com/pfinette/post.git
cd post
./install.sh --build-only   # builds .build/bundle.noindex/Post.app
./install.sh                # also copies it to /Applications/Werkzeuge
```

`APPS_DIR=/Applications ./install.sh` installs somewhere else. `swift test` runs the schedule, parsing, reply-all, MIME, window-swap and state-file tests.

`POST_DEMO=1 swift run` runs on canned mail with no network and no saved state. Demo sends print the message instead of sending it. Other demo values open one screen each:

| `POST_DEMO=` | Shows |
|---|---|
| `empty` | No round, so only the menu bar icon |
| `signin` | The sign-in screen |
| `read`, `html` | A plain or an HTML message |
| `reply` | A reply in progress |
| `compose` | New mail |
| `code` | A sign-in code mail in the reader |

`POST_APPEARANCE=light` or `dark` pins the theme.

## Layout

| Path | Contents |
|---|---|
| `Sources/Post/main.swift` | App delegate, windows, menu bar icon, menus, keys |
| `Sources/Post/Carrier.swift` | Schedule timer, rounds, state file, reading, sending |
| `Sources/Post/Gmail.swift` | OAuth (loopback and PKCE), Keychain, Gmail API |
| `Sources/Post/Letter.swift` | Full messages, address parsing, reply all |
| `Sources/Post/Outgoing.swift` | Markdown to HTML, sign-off, MIME |
| `Sources/Post/Composer.swift` | Drafts, the composer and the To field |
| `Sources/Post/Book.swift` | Contacts for suggestions |
| `Sources/Post/Schedule.swift` | Delivery slots on the wall clock |
| `Sources/Post/Views.swift` | List, reader, footer keys and the menu bar posthorn |
| `Sources/Post/Theme.swift` | Colors, type and keys |
| `assets/icon.svg` | App icon source. `icon.png` is its 1024 px render, made with the hardware-ui `render_icon.swift` |
| `install.sh` | Builds, signs and installs the .app |

## Credits

The posthorn is the logo of the former Deutsche Bundespost, from [Wikimedia Commons](https://commons.wikimedia.org/wiki/File:Posthorn_Logo_Dt_Bundespost.svg). As an official work of a German public body it is in the public domain under § 5 of the German copyright act. Its yellow is RAL 1032, the Bundespost color. Post is not affiliated with Deutsche Post or any postal service.

Post is set in Akkurat by Lineto where it's installed, and in the system font everywhere else. Akkurat is a paid font, so this repo doesn't include it.

## License

Post is under the [MIT License](LICENSE). It is provided AS IS, without warranty of any kind. The author accepts no liability for any damage from using it. Post has no dependencies beyond Apple's frameworks.
