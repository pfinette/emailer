# Emailer Mini

Emailer's menu bar helper. A paper plane in the menu bar checks Gmail on a schedule and puts a dot ahead of its tip when new unread inbox mail has come. A click on the dot opens Emailer on its inbox (`emailer://inbox`), and the dot goes. It was Post, in its own repo, then Darty, then Dart Mini, until 2026-12-16.

## What it does

- **Rounds.** Every hour (or 90 or 120 minutes, set in the menu) it looks for unread inbox mail since the last round. Rounds land on a fixed grid from midnight.
- **The dot.** New mail puts up the dot. It never shows a count or a time.
- **Mail read elsewhere.** Between rounds it checks whether the mail behind the dot is still unread. Once it's all read, archived or trashed in Emailer or Gmail, the dot clears.
- **The menu.** Without a dot, a click opens a menu: Open Emailer, Fetch Now (⌘R), the next delivery, Deliver Every and Quit. With a dot, a right-click or ⌃-click opens it.
- **Login.** It adds itself to Login Items at its first launch, once. Switching it off in System Settings sticks.

## Files

- `~/.config/emailer-mini/client.json` is the Google OAuth client, the same kind Emailer uses.
- `~/.config/emailer-mini/state.json` holds the schedule and the mail behind the dot. New fields must be optional, so old files still load (`SavedTests`).
- The Keychain item `local.emailermini.readonly` / `gmail-refresh-token` holds the sign-in. It is read-only Gmail access (`gmail.readonly`), since Emailer Mini only lists mail.

## Build

`../install.sh` builds and installs Emailer and Emailer Mini together. `./install.sh` installs Emailer Mini alone.

`EMAILER_MINI_DEMO=1 swift run` runs with no network and puts up the dot on its first round. `EMAILER_MINI_DEMO=empty` delivers nothing, and `EMAILER_MINI_DEMO=signin` shows the sign-in screen.

| File | What it holds |
|---|---|
| `Sources/EmailerMini/main.swift` | App delegate, sign-in window, menu bar icon and menu, login item |
| `Sources/EmailerMini/Carrier.swift` | Schedule timer, rounds, the dot, state file |
| `Sources/EmailerMini/Gmail.swift` | Its two Gmail calls: new unread mail, and whether the mail behind the dot is still unread |
| `../gmail/Sources/Gmail.swift` | GmailKit, shared with Emailer: OAuth (loopback and PKCE), Keychain, authorized calls |
| `Sources/EmailerMini/Schedule.swift` | Delivery slots on the wall clock |
| `Sources/EmailerMini/Views.swift` | Sign-in screens and the menu bar plane |
| `Sources/EmailerMini/Theme.swift` | Colors and type |

The plane is Phosphor's `paper-plane-tilt` in bold (MIT).
