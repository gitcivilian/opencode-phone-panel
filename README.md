# OpenCode Control Panel

Double-click **Open OpenCode Phone Panel.cmd**. Requires Windows and OpenCode V2. The panel runs locally and does not install anything or modify access just by opening.

- **Open laptop sessions** opens the built-in OpenCode web app in a small app-style Edge or Chrome window (or in your default browser if neither is installed). Open a session to read and send messages, attach files, or start a new session. The window uses the shared local OpenCode service and does not change the phone connection or internet tunnel.
- **Set owner password** creates one reusable password (16–64 printable characters) on the laptop. The panel saves a salted password hash, not the password itself. The password is never sent to the phone or over the enrollment route. There is no password reset in the panel. Keep it in a password manager and lock Windows when you step away; this is a panel-level control, not protection against someone controlling your Windows account.
- **Enroll phone** opens a five-minute wireless enrollment window (OpenCode Mobile 1.14+, Node.js 22+). Scan the QR, tap **Show my code**, then click **Confirm phone** on Windows and enter the phone's displayed code and your same owner password. Only that phone's public certificate is registered. A copied QR can request a code but cannot approve itself. The separate enrollment route cannot reach OpenCode and closes after one approval, five incorrect owner-password attempts, or five minutes online.
- **Start metered stream** starts the encrypted OpenCode route after enrollment. It forwards connections only from the enrolled phone, which must still sign in to OpenCode. No USB or enrollment passphrase is needed for normal use.
- **Pair phone** displays the private, one-use OpenCode sign-in QR once the stream is online. Scan it in the app or use **Copy link**. The QR and link expire after five minutes; neither works from an unenrolled device. **Open OpenCode** reuses the saved sign-in (valid for 30 days from pairing in OpenCode V2.3.2). Keep the laptop awake and online and the panel open when using the route.
- **Revoke phone** removes the enrolled public certificate and requires your owner password. Stop the stream first to close existing connections. Then use **Enroll phone** to set up a replacement with the same owner password. This revokes access through the metered route, not through other OpenCode routes or local sign-ins.
- **Wireless phone stream** shows totals and current speed in both directions for the metered route only. It counts the forwarded data (including HTTP/WebSocket framing), not encryption overhead, AI provider requests, local laptop sessions, USB, or the old tunnel. The totals start again when you start the stream. **Stop metered stream** or closing the panel disconnects that route. The Android **App data** meter is Android's separate per-app count, not a copy of these counters.
- **Old internet tunnel** must stay off because it does not enforce the phone key. The panel verifies that it is off before starting the metered route. **Turn off old tunnel** briefly restarts OpenCode and may interrupt active work. Turning off a tunnel does not revoke stored OpenCode sign-ins; changing the OpenCode server password does.

For a fresh source checkout, run `npm ci --ignore-scripts` in `stream-meter` to install the locked dependencies. The desktop installation already includes them.

Read-only smoke test (does not open the tunnel):

```powershell
powershell.exe -NoProfile -STA -File .\PhonePanel.ps1 -SelfTest
```

`node --test device-tls.test.mjs relay.test.mjs` in `stream-meter` tests enrollment, the guarded SDK TLS channel, and metering locally (requires `openssl` on PATH or `OPENSSL_BINARY`). The TLS hook intentionally refuses to start with a different SDK source hash; review and rerun the test before updating the SDK.
