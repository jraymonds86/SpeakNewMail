# SpeakNewMail

A small macOS utility that reads **incoming** Apple Mail messages aloud — sender and subject — via text-to-speech, triggered by a Mail rule.

When new mail arrives it announces something like *"You have mail. One new message. New message from Jane Doe. Subject, lunch tomorrow."* It's built for at-the-desk awareness: it speaks only genuinely new mail, batches messages that arrive together, and stays silent whenever other audio is playing.

## Features

- Speaks sender name and subject for incoming mail
- Detects replies and forwards, and strips `Re:` / `Fwd:` prefixes before speaking
- **Batches** multiple messages that arrive at once and announces them in one pass (capped, with "…and N more")
- **Absolute audio gate** — never talks over music, a call, or video; it waits for quiet
- **Recency filter** — ignores old messages that Mail re-processes during a sync or reconnect
- **De-duplication** — the same message is never read twice
- **Speech sanitization** — strips the punctuation that makes TTS say "inches" or "feet" after a number, plus other speech-engine landmines
- Optional debug log for troubleshooting

## How it works

```
  new mail arrives
        │
        ▼
  Mail rule  ──►  SpeakNewMail.scpt   (the stub — runs inside Mail)
                        │   waits for Mail to index the message,
                        │   reads sender/subject, filters junk +
                        │   old mail + duplicates
                        ▼
                  SpeakNewMail.app    (stay-open applet)
                        │   queues the message, and in its idle loop
                        │   waits for quiet, then speaks via `say`
                        ▼
                     🔊  spoken announcement
```

The two-file split is required, not stylistic: **Mail's "Run AppleScript" rule picker only lists compiled `.scpt` files, not `.app` bundles** — but the batching/idle logic needs a *stay-open applet*. So a tiny `.scpt` stub is what Mail can see and invoke, and it hands the work off to the applet.

- **`SpeakNewMail.scpt`** (the stub) — Mail's rule invokes this. It runs in Mail's own process, where the incoming message references are valid. It pauses briefly for Mail to finish indexing the new message, extracts the sender and subject, applies the filters, and forwards the survivors to the applet.
- **`SpeakNewMail.app`** (the applet) — a stay-open AppleScript applet. It receives plain text (never live message references, which don't survive crossing process boundaries), queues it, and in its `on idle` loop decides when it's appropriate to speak.

## Requirements

- macOS with Apple Mail
- A text-to-speech voice installed. The default configuration uses **Serena (Premium)**; change `theVoice` in the applet to any installed voice (System Settings → Accessibility → Spoken Content → System Voice → Manage Voices).

## Installation

### 1. Build the applet

Open `SpeakNewMail.applescript` in **Script Editor**, then **File → Export…**

- **File Format:** Application
- ☑︎ **Stay open after run handler**
- ☐ Show startup screen

Save it as `SpeakNewMail.app`. It can live anywhere LaunchServices can find it — `~/Applications/` is fine, as is the Application Scripts folder used below.

### 2. Install the stub

Open `SpeakNewMail-stub.applescript` in Script Editor and **File → Save** as a compiled **Script** (`.scpt`) at:

```
~/Library/Application Scripts/com.apple.mail/SpeakNewMail.scpt
```

(Create the folder if it doesn't exist.)

### 3. Create the Mail rule

**Mail → Settings → Rules → Add Rule.** Set the conditions to match the mail you want announced (e.g. *Every Message*, or filter to specific senders/accounts), then add the action:

> **Run AppleScript → SpeakNewMail**

### 4. Grant automation permission

The first time the stub forwards to the applet, macOS will ask to let Mail control SpeakNewMail. To surface the prompt deliberately: bring **Mail to the front**, select a recent message, and choose **Message → Apply Rules**, then click **Allow**. You can confirm it afterward under **System Settings → Privacy & Security → Automation → Mail**.

## Optional: hide the Dock icon

By default the applet shows a Dock icon while it's running. To make it a background agent (no Dock icon, no menu bar, no Cmd-Tab presence):

```bash
plutil -insert LSUIElement -bool true \
    ~/Library/Application\ Scripts/com.apple.mail/SpeakNewMail.app/Contents/Info.plist
```

Adjust the path if your `.app` lives elsewhere.

> **Important — this breaks the code signature.** Script Editor ad-hoc-signs the applet on export. Editing `Info.plist` (or re-exporting) invalidates that signature, and macOS will then refuse to let Mail send Apple events to the applet, with:
>
> `Not authorized to send Apple events to SpeakNewMail`
>
> Re-sign the bundle to give it a valid identity again (a `--deep is deprecated` warning is harmless):

```bash
codesign --force --deep --sign - \
    ~/Library/Application\ Scripts/com.apple.mail/SpeakNewMail.app
```

> Then re-grant the automation permission (Mail frontmost → **Message → Apply Rules** → **Allow**). **Any time you re-export the applet or edit its bundle, repeat the re-sign + re-grant.**

## Configuration

All settings are `property` declarations at the top of each source file. Edit, then re-save (stub) or re-export (applet).

### Stub — `SpeakNewMail-stub.applescript`

| Property | Default | Purpose |
|---|---|---|
| `announceJunk` | `false` | Announce junk mail too |
| `settleDelay` | `3.5` | Seconds to wait for Mail to finish indexing the new message before reading it. **Load-bearing** — too low and the script reads the wrong (often currently-selected) message. |
| `freshWindowSeconds` | `600` | Only announce mail received within this window (10 min). The guard against old mail resurfacing during a sync/reconnect. |
| `seenIdsPath` | `~/.speaknewmail_seen` | De-dup file (recent Message-IDs) |
| `maxSeenIds` | `1000` | Cap on the de-dup file |

### Applet — `SpeakNewMail.applescript`

| Property | Default | Purpose |
|---|---|---|
| `theVoice` | `"Serena (Premium)"` | TTS voice (must be installed) |
| `voiceVolume` | `"0.7"` | Speaking volume, 0.0–1.0 |
| `maxAnnouncePerBatch` | `5` | Cap on individual announcements per batch; the rest become "and N more" |
| `idleInterval` | `2` | Idle poll interval in seconds |
| `maxQueueAgeSeconds` | `30` | Force-flush the queue after this long if Mail's "busy" flag sticks. **Does not** override the audio gate. |
| `debug` | `true` | Write a trace to `~/SpeakNewMail.log`; set `false` once stable |

## Troubleshooting

With `debug` enabled the applet logs to `~/SpeakNewMail.log`. Watch it live while you send yourself a test message:

```bash
tail -f ~/SpeakNewMail.log
```

| Symptom | Likely cause |
|---|---|
| Nothing spoken, no log activity | The file Mail runs isn't a stay-open applet, or the rule points at the wrong file. Confirm the rule targets SpeakNewMail and that the `.app` was exported with **Stay open after run handler**. |
| `Not authorized to send Apple events to SpeakNewMail` | The applet's signature is invalid, usually after a bundle edit. Re-sign and re-grant (see above). |
| It reads the wrong / previously-selected message | `settleDelay` is too short; Mail hadn't finished indexing the new arrival yet. |
| Old mail announced after launch/reconnect | Mail re-applies rules during syncs. Confirm/lower `freshWindowSeconds`. |
| A number is read as "inches" / "feet" | The speech sanitizer strips the quote characters that trigger this — make sure you're running the current applet. |

## Design notes

Two points in the pipeline are deliberately *patient*, and everything else just decides what's worth saying:

1. **The settle delay** (stub) waits for Mail to be ready to be *read* — the message references Mail hands a rule can be positional, and reading them before indexing finishes resolves to the wrong message.
2. **The audio gate** (applet) waits for the room to be *quiet* before speaking, and is absolute — it is never overridden by the queue-age timeout.

Between those, the filters (recency, dedup) and batching decide *what* gets announced. The applet receives only plain strings from the stub; it never queries Mail about a specific message, which avoids the cross-process reference problem entirely.

## Credits

The original inspiration was a set of scripts that circulated as **"SayMailThreaded"** — the variant this was rebuilt from had a filename like `SayMailThreaded___ctl-z.scpt` (the `___ctl-z` suffix being a [FastScripts](https://red-sweater.com/fastscripts/) keyboard-shortcut naming convention). It descends from the long lineage of "speak sender and subject" Mail scripts shared on Apple's discussion forums going back to the late 2000s.

I was unable to locate the original author to credit properly. **If you recognize the source, please open an issue or PR so attribution can be added.** This project is a substantial rewrite, but it owes its core idea — *collect incoming mail, then speak it from a stay-open applet* — to that earlier work.