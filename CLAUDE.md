# CLAUDE.md — Post

SwiftUI app, no dependencies. See README.md for setup and keys.

## Layout

- `Sources/Post/main.swift` — app delegate, windows (main, New mail), menu bar icon and its menu, keys, `Keeper` (shows and hides the main window)
- `Sources/Post/Carrier.swift` — schedule timer, rounds, state file, reader and draft state, sending, demo mail
- `Sources/Post/Gmail.swift` — OAuth (loopback + PKCE), Keychain, list, full read, still-unread check, trash, send, mark read
- `Sources/Post/Letter.swift` — full messages from Gmail's JSON, address parsing, reply all, not-me list
- `Sources/Post/Outgoing.swift` — markdown to HTML, sign-off, header encoding, MIME, ⌘B/⌘I/⌘K marks
- `Sources/Post/Composer.swift` — `Draft`, the composer and the To field with suggestions from Contacts and Sent
- `Sources/Post/Book.swift` — Contacts, read into memory
- `Sources/Post/Recipients.swift` — the recipient index from Sent: full scan with checkpoint, history sync, ranking, merge with Contacts
- `Sources/Post/Schedule.swift` — delivery slots on the wall clock
- `Sources/Post/Views.swift` — list, reader, HTML mail view, footer, `MenuHorn` (the menu bar icon)
- `Sources/Post/Theme.swift` — color tokens, Akkurat with the system font as fallback, `Headline`, footer keys, Send, the trackless scroll bar
- `Tests/` — schedule, parsing, reply all, MIME and markdown, window show and hide, row pruning and merging, recipient index (against a fake Gmail)
- `assets/posthorn.svg` — the Deutsche Bundespost posthorn (public domain). The menu bar icon draws it directly
- `assets/icon.svg` — app icon source. `icon.png` is its render: `swift ~/Werkstatt/reference/hardware-ui/scripts/render_icon.swift assets/icon.svg assets/icon.png 1024`

## Rules

- The look is hardware-ui's quiet form, after Dodo. Warm greys, sentence case, no bold, and space instead of lines. Bundespost yellow (RAL 1032 `#DDB20F`, ink `#231F20`) appears only on Send.
- The largest text says where you are. Post's own headlines are 26 pt and subjects 22 pt, at the same spot in the reader and the reply.
- The footer prints each key in ink before its word. Pascal chose this over buttons, because Post is worked with single letters.
- Errors are ink words beside the window's own buttons, never red. `describe` puts the short version on the first line and the details below it, for the tooltip.
- Akkurat is a paid font. Never commit it. It sits high in its line box, so centered text needs `.offset(y: Theme.drop(size))`.
- HTML mail sits on a white sheet in both themes.
- Between rounds only the menu bar posthorn shows. It never shows a time or a count, because both invite checking. A dot means a round is waiting, and the icon dims on an error. While the dot shows, a click opens the round instead of the menu.
- Post is an accessory app (`LSUIElement`): no Dock icon, no ⌘-Tab entry. The New mail window floats so a draft can't get buried.
- A round that brings mail shows the window without focus, so typing elsewhere can't trigger triage keys.
- Footer keys and Send never take keyboard focus (`.focusable(false)`). A focused key would take Space, which is Keep in a round and typing in a draft.
- Every launch centers the window. Nothing about positions is saved.
- Never make `applicationShouldTerminateAfterLastWindowClosed` return true. Hiding the window between rounds would quit the app.
- `~/.config/post/state.json` and the Keychain item `local.post` / `gmail-refresh-token` keep their shapes. New state fields must be optional (`SavedTests` checks an old file still loads). Changing either signs Pascal out or resets his schedule.
- Message bodies and contacts never touch disk. `letters` lives in memory and drops a body when its row leaves.
- The recipient index is the one exception. `~/.config/post/recipients.json` holds address, name, send count and last date for everyone in Sent, plus the scan's checkpoint. Deleting it makes Post rescan.
- The first scan reads about 29,000 Sent messages one at a time, which takes about an hour. Keep it sequential and paced: Gmail answers 403 rateLimitExceeded when reads come too fast, and `patiently` honors Retry-After. Later syncs read only Gmail's history since the last one.
- Suggestions leave out the account and `not-me.txt`.
- Every 30-second tick between rounds asks Gmail which rows on screen are still unread in the inbox and drops the rest, so mail handled in Gmail leaves Post. The mail open in the reader stays until you leave it.
- Rounds overlap the last one by 10 minutes, because Gmail's search lags delivery. `seen` holds the last round's listed ids so the overlap never shows mail twice. `rows` keeps the round on screen across a quit.
- In a draft only esc, ⌘↵ and ⌘B/⌘I/⌘K belong to Post; every other key is typing. The key monitor in `main.swift` decides this, so check it when adding a key.
- Outgoing HTML carries no font, size or color. Every mail ends with exactly one empty line, then the lines of `~/.config/post/signature.txt`, read when a draft opens. No file, no sign-off.
- Sending is optimistic. A refused send comes back in the New mail window with its text.
- Test UI changes with `POST_DEMO=1` (canned mail), `empty` (no round, only the menu bar icon), `signin`, `read`, `html`, `reply`, `compose` or `code` only. Demo sends print the MIME. `POST_APPEARANCE=light|dark` pins the theme. Don't put real addresses in tests or demo data.
