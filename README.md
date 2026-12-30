# Emailer

> I built Emailer for my own use. It has no releases, no support and no roadmap. Fork it freely.

![Emailer's inbox](assets/screenshot.png)

Emailer is a keyboard-first Gmail client for macOS. It covers triage, reading, replying and composing, with one key per action. It follows early Superhuman, without the AI. The inbox is a plain list with no counts, and a quiet group of views holds the mail you don't need to see right away.

![Replying to a thread](assets/reply.png)

## How it works

- **One key per action.** J and K move, ↵ opens, E archives, # trashes, S stars, R, A and F reply, reply all and forward, Z undoes. ? shows every key.
- **The inbox and the quiet group.** The inbox is the default view. Starred, bulk, newsletter, spammy and rescued sit one key away (G then S, B, N, P or R). B goes back to the inbox. Bulk, newsletter and spammy are Gmail labels you create and fill with your own filters, and rescued is a label too. Emailer shows them by name and tells you when Gmail has no such label.
- **Deliveries.** Bulk, newsletter and spammy hold new mail back until the next delivery, at 5:30, 11:00 and 16:00. ⌘R delivers now. Nothing shows a count.
- **⌘K.** The command palette lists every action with its key. Typing a query and pressing ↵ searches Gmail. `/` opens it for search directly.
- **Search.** Any Gmail search works. Esc or U ends it.
- **Sign-in mail (⌘L).** Finds the code or magic link mail of the last half hour, wherever a filter put it, and opens the newest.
- **Open in Gmail (⌘G).** Opens the thread, or Gmail itself, in the browser under the account Emailer uses.
- **Reading.** Mail shows as plain text where it can. H flips between text and HTML. Remote images stay blocked until you press I. N and P pick one mail in a thread, ; expands them all, Space opens attachments in Quick Look, and ⌘S saves them to Downloads.
- **Writing.** Replies open beside the thread: the window widens for them and goes back after. On a small screen they open above it. New mail gets its own window. The body is Markdown (⌘B, ⌘I, ⌘K, lists), and the mail goes out as plain text and HTML. ⌘⇧C and ⌘⇧B add Cc and Bcc, ⌘⇧A attaches a file, ⌘↵ sends.
- **Reply from the right address.** A mail to one of your Gmail send-as aliases is answered from that alias. Reply all leaves out your own addresses and the ones in `not-me.txt`.
- **Sign-off and footer.** A sign-off goes under every mail. A footer goes under your first mail in a thread, and only from the account's own address.
- **Cover.** Emailer opens behind a plain cover so the inbox doesn't pull you in. Esc lifts it, and it comes back after ten minutes away.

- **Drafts.** An unsent mail stays on this Mac in `~/.config/emailer/drafts` and comes back at the next launch, open where you left it. Quitting waits for a mail that is still going out.
- **Unsubscribe (X).** Press twice to review an unsubscribe draft or open the list’s HTTPS page. Emailer never sends the request automatically.
- **View → Clean Markdown** reveals bold, italic and inline code marks at the caret. Click a linked word or press ⌘K to edit the destination. Double equals stay visible because mail has no highlight style.
- **Links.** An address you click anywhere starts a mail here. Emailer makes itself the default mail app at its first launch, once, and macOS doesn't ask. Mail's settings change it back. `emailer://thread/<id>` opens one Gmail thread, and Dodo uses it for the Gmail links in its todos. `emailer://new` starts a new mail. If Emailer wasn't running, only that mail shows, and Emailer quits once you send or discard it.

## Keys

| Key | Does |
|---|---|
| J K ↑ ↓ | Move, or next and previous thread |
| ↵ O | Open |
| E | Archive, or take out of this view |
| W | Watch in Dodo: a waiting todo with a check-back date and the Gmail link, then archive |
| # | Trash |
| S | Star or unstar |
| ⇧U | Mark unread |
| M | Move to the inbox |
| X | Press twice to review an unsubscribe request |
| Z | Undo up to 50 actions covering up to 100 threads per view |
| R A F | Reply, reply all, forward |
| C | New mail |
| / | Search Gmail |
| G then I S B N P R | Go to a view |
| B | Back to the inbox |
| ⇥ ⇧⇥ | Round of the inbox, bulk, newsletter, spammy and rescued, from the list. It skips empty views, and waits a moment for one it hasn't checked yet |
| H I ; | Text or HTML, images, expand all |
| N P | Pick a mail down or up the thread |
| Space, ⌘S | Quick Look the files, save them |
| ⌘K ⌘L ⌘G ⌘R | Commands, sign-in mail, open in Gmail, deliver now |
| ⌘⌫ | Trash everything in a quiet view |
| esc U | Back to the list, or end a search |
| ? | All keys |

## Emailer Mini

[Emailer Mini](mini/README.md) is the menu bar helper. A paper plane in the menu bar checks Gmail on a schedule and puts a dot ahead of its tip when new mail has come. A click opens Emailer on its inbox through `emailer://inbox`. It was Post in its own repo until December 2026, and its history is merged in here.

## Install

Emailer is build-only. There is no download, so you build it on your own Mac as [Build](#build) describes. It needs macOS 15 Sequoia or later.

## Setup

Emailer talks to Gmail through an OAuth client you create yourself.

1. In Google Cloud, create a project, turn on the Gmail API and set up the consent screen.
2. Create an OAuth client of type Desktop app and download its JSON.
3. Save it as `~/.config/emailer/client.json`. Emailer Mini reads its own copy at `~/.config/emailer-mini/client.json`, and the same file works.
4. Open Emailer and sign in. It opens the browser, asks for `gmail.modify` (read, label, trash and send), and keeps the refresh token in the Keychain under `local.emailer`. Emailer Mini asks for `gmail.readonly` only.

Create the Gmail labels `bulk`, `newsletter`, `spammy` and `rescued`, and filter mail into them as you like. Without them, those views say Gmail has no such label.

These optional files live in `~/.config/emailer`.

| File | Holds |
|---|---|
| `signature.txt` | The sign-off under every mail, as you type it |
| `footer.txt` | Markdown lines under your first mail in a thread |
| `not-me.txt` | One address per line that reply all never writes to. `#` starts a comment |

## Build

Requires Xcode or the Command Line Tools with Swift 6.

```sh
git clone https://github.com/pfinette/emailer.git
cd emailer
./install.sh              # builds Emailer and Emailer Mini, then installs both
./install.sh --build-only # stops at .build/bundle.noindex/Emailer.app
```

`install.sh` puts both apps in `/Applications/Werkzeuge`. Set `APPS_DIR` to install them somewhere else.

`EMAILER_DEMO=1 swift run` runs on made-up mail and talks to no one. `EMAILER_DEMO=read`, `reply`, `html`, `images`, `zero`, `rest` and `cover` open other states, and `EMAILER_APPEARANCE=light` or `dark` pins the look.

## Font

The window is set in Akkurat when it's installed, as in the screenshots. Akkurat is a paid font, so the repo doesn't carry it, and Macs without it get the system font.

## License

MIT. No dependencies beyond Apple's frameworks and [TextKit](https://github.com/pfinette/textkit), the text editor my Mac apps share (MIT). The icon is the Phosphor `paper-plane-tilt` glyph (MIT).
