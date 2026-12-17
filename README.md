# token-usage

Menu-bar and desktop widget for Cursor, Gemini, and Claude usage limits on macOS. It refreshes every 5 minutes. **Refresh** checks immediately.

| Service | Limits |
| --- | --- |
| Cursor | Weekly included pool. Cursor does not have a 5-hour window. |
| Gemini | 5-hour and weekly quotas from the Antigravity CLI (`agy`), including the Claude & GPT model pool. |
| Claude | 5-hour and weekly quotas from the Claude Code sign-in. |

The menu bar reads **Token Usage:** followed by each provider’s icon and a color dot. Green is under 75%, yellow is under 99%, and red is 100%. The same colors are used on the bars.

## Requirements

- macOS 14 or later
- Swift, from Xcode or the Command Line Tools (`xcode-select --install`)
- Cursor, signed in on this Mac
- [Antigravity CLI](https://antigravity.google/docs/cli) (`agy`) on `PATH` or at `~/.local/bin/agy`, signed in
- Claude Code, signed in on this Mac (`claude`)

## Install

```bash
git clone https://github.com/Stavrenas/token-usage.git
cd token-usage
./scripts/install.sh
```

The script builds a release binary, installs `~/Applications/AI Usage.app`, and opens it. Run it again after you pull updates.

The first time you open the app, macOS may refuse an ad-hoc signature. Use the **Allow the app to open** step below, then run `open "$HOME/Applications/AI Usage.app"` again.

## macOS settings

These are the only Settings and prompts the app needs. Leave every other Privacy & Security switch off.

### Allow the app to open

System Settings → **Privacy & Security**. Near the bottom, if macOS says **"AI Usage" was blocked**, click **Open Anyway** and confirm. You can also right-click `AI Usage.app` in Finder and choose **Open**.

### Keychain (Claude)

Claude’s 5-hour and weekly numbers come from the existing Claude Code login. The app asks `/usr/bin/security` to read the keychain item **Claude Code-credentials**. It does not copy that item anywhere else.

If macOS shows a keychain prompt, click **Always Allow**. Denying it leaves the Claude card unsigned-in until the next refresh after you allow it.

### Login Items (optional)

The **Login** switch in the widget registers the app to open at login.

If the switch does not stick, approve it in System Settings → **General** → **Login Items & Extensions**. Enable **AI Usage** under **Open at Login**.

### Accessibility

System Settings → **Privacy & Security** → **Accessibility** does not need **AI Usage**. The widget does not control other apps, click the screen, or read other windows.

These Privacy & Security lists also stay empty for this app:

- Full Disk Access
- Screen & System Audio Recording
- Automation
- Files and Folders

Cursor’s sign-in is read from your own `~/Library/Application Support/Cursor` database. Gemini is read by running `agy usage`. Both work with a normal unsandboxed app and do not need those toggles.

## Use

- Drag the panel anywhere. The position is remembered.
- **Refresh** checks all three services now. Otherwise the panel updates every 5 minutes.
- **Hide** closes the desktop panel. Open it again from the menu-bar item, or from **Show**.
- **Behind windows** lets normal windows cover the panel. **Above windows** keeps it on top.
- **Quit** exits the app.

If the Cursor card says the session expired, press **Log in**. Token Usage tries to renew the saved Cursor sign-in, and otherwise opens Cursor’s sign-in page in your browser. Claude Code and `agy` are signed in on their own.

## Check from the terminal

```bash
swift build -c release
.build/release/AIUsageWidget --print
```

That prints percents and reset times only.
