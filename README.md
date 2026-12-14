# Post

> I built Post for my own use. It has no releases, no support and no roadmap. Fork it freely.

Post is a small macOS app that keeps you out of your inbox. Once an hour (or every 90 or 120 minutes) it checks Gmail for new unread inbox mail. When there is some, a dot appears on its posthorn in the menu bar. Click the dot and your mail client opens on the inbox. The rest of the time Post is a small posthorn and nothing else.

## Why

I have a bad email habit. My Gmail tab sits open all day, and I check it far more often than any inbox deserves. The standard advice – do email a few times a day – never stuck, because the tab is always one click away. Post moves my inbox out of reach. It looks for new mail on a schedule and says so with a dot, and I go to the mail only when the dot is there.

Versions up to 0.7 listed each round and let me read, reply and write in Post itself. In 0.8 that work moved to Telex, a separate mail client of mine, and Post went back to its one job: the timer and the dot.

## How it works

- **Rounds.** Post looks for unread inbox mail since the last round. Mail your Gmail filters move out of the inbox never counts. Rounds land on a fixed grid from midnight, so every 60 minutes means on the hour.
- **The dot.** New mail puts a dot on the posthorn. Clicking the dot opens `telex://inbox`, which brings Telex up on its inbox, and the dot goes away. Without Telex installed, the click opens Gmail in your browser.
- **Mail read elsewhere.** Between rounds Post checks whether the mail behind the dot is still unread in the inbox. Once you've read, archived or deleted all of it somewhere else, the dot goes away by itself.
- **The menu.** Without a dot, a click on the posthorn opens a menu: Open Telex, Fetch Now, the next delivery time, Deliver Every and Quit.
- **Fetching early.** Fetch Now (⌘R) runs a round right away. Post counts these, and the menu shows how many you fetched early today.
- **No countdown.** The icon never shows time, because a countdown invites checking. It dims while Gmail can't be reached.
- **A crowded menu bar.** macOS may tuck a new icon behind its « overflow. ⌘-drag the posthorn out to keep it in view.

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

Post asks for one scope, `gmail.modify`, which it shares with earlier versions so an update needs no new sign-in. Since 0.8 Post only reads which inbox mail is unread. It never changes, sends or deletes mail.

## Privacy

Post talks only to Google. There is no server and no analytics. Your refresh token lives in the macOS Keychain. Post's state lives in `~/.config/post/state.json`: the schedule and the Gmail ids of the mail behind the dot, never senders, subjects or bodies.

## Build from source

Needs the Xcode command-line tools (`xcode-select --install`) with Swift 6.

```sh
git clone https://github.com/pfinette/post.git
cd post
./install.sh --build-only   # builds .build/bundle.noindex/Post.app
./install.sh                # also copies it to /Applications/Werkzeuge
```

`APPS_DIR=/Applications ./install.sh` installs somewhere else. `swift test` runs the schedule, round, window and state-file tests.

`POST_DEMO=1 swift run` runs with no network and no saved state, and its first round puts up the dot. `POST_DEMO=empty` delivers nothing, and `POST_DEMO=signin` shows the sign-in screen. `POST_APPEARANCE=light` or `dark` pins the theme.

## Layout

| Path | Contents |
|---|---|
| `Sources/Post/main.swift` | App delegate, the sign-in window, menu bar icon and menus |
| `Sources/Post/Carrier.swift` | Schedule timer, rounds, the dot, state file |
| `Sources/Post/Gmail.swift` | OAuth (loopback and PKCE), Keychain, Gmail API |
| `Sources/Post/Schedule.swift` | Delivery slots on the wall clock |
| `Sources/Post/Views.swift` | The sign-in screens and the menu bar posthorn |
| `Sources/Post/Theme.swift` | Colors and type |
| `assets/icon.svg` | App icon source. `icon.png` is its 1024 px render, made with the hardware-ui `render_icon.swift` |
| `install.sh` | Builds, signs and installs the .app |

## Credits

The posthorn is the logo of the former Deutsche Bundespost, from [Wikimedia Commons](https://commons.wikimedia.org/wiki/File:Posthorn_Logo_Dt_Bundespost.svg). As an official work of a German public body it is in the public domain under § 5 of the German copyright act. Its yellow is RAL 1032, the Bundespost color. Post is not affiliated with Deutsche Post or any postal service.

Post is set in Akkurat by Lineto where it's installed, and in the system font everywhere else. Akkurat is a paid font, so this repo doesn't include it.

## License

Post is under the [MIT License](LICENSE). It is provided AS IS, without warranty of any kind. The author accepts no liability for any damage from using it. Post has no dependencies beyond Apple's frameworks.
