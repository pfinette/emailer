# Dart Mini

Dart's menu bar helper. A paper plane in the menu bar checks Gmail on a schedule and puts a dot ahead of its tip when new unread inbox mail has come. A click on the dot opens Dart on its inbox (`dart://inbox`), and the dot goes. It was Post, in its own repo, then briefly Darty, until 2026-12-14.

## What it does

- **Rounds.** Every hour (or 90 or 120 minutes, set in the menu) it looks for unread inbox mail since the last round. Rounds land on a fixed grid from midnight.
- **The dot.** New mail puts up the dot. It never shows a count or a time.
- **Mail read elsewhere.** Between rounds it checks whether the mail behind the dot is still unread. Once it's all read, archived or trashed in Dart or Gmail, the dot clears.
- **The menu.** Without a dot, a click opens a menu: Open Dart, Fetch Now (⌘R), the next delivery, Deliver Every and Quit.
- **Login.** It adds itself to Login Items at its first launch, once. Switching it off in System Settings sticks.

## Files

- `~/.config/dart-mini/client.json` is the Google OAuth client, the same kind Dart uses.
- `~/.config/dart-mini/state.json` holds the schedule and the mail behind the dot. New fields must be optional, so old files still load (`SavedTests`).
- The Keychain item `local.dartmini.readonly` / `gmail-refresh-token` holds the sign-in. It is read-only Gmail access (`gmail.readonly`), since Dart Mini only lists mail.

## Build

`../install.sh` builds and installs Dart and Dart Mini together. `./install.sh` installs Dart Mini alone.

`DART_MINI_DEMO=1 swift run` runs with no network and puts up the dot on its first round. `DART_MINI_DEMO=empty` delivers nothing, and `DART_MINI_DEMO=signin` shows the sign-in screen.

| File | What it holds |
|---|---|
| `Sources/DartMini/main.swift` | App delegate, sign-in window, menu bar icon and menu, login item |
| `Sources/DartMini/Carrier.swift` | Schedule timer, rounds, the dot, state file |
| `Sources/DartMini/Gmail.swift` | Its two Gmail calls: new unread mail, and whether the mail behind the dot is still unread |
| `../gmail/Sources/Gmail.swift` | GmailKit, shared with Dart: OAuth (loopback and PKCE), Keychain, authorized calls |
| `Sources/DartMini/Schedule.swift` | Delivery slots on the wall clock |
| `Sources/DartMini/Views.swift` | Sign-in screens and the menu bar plane |
| `Sources/DartMini/Theme.swift` | Colors and type |

The plane is Phosphor's `paper-plane-tilt` in bold (MIT).
