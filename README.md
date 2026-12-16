# QRDeepLinkDemo

A POC for "scan a QR code, install the app, and the app still knows what you scanned".

You can scan with the **iPhone Camera app** or with the **in-app scanner**. Each QR code
carries `src` (source), `cmp` (campaign), `med` (medium), `ref` (referrer), `ts`
(created) and any extra keys. The app shows those plus how the data arrived: in-app
camera, photo, link, or first launch after install. It also shows the time, device, OS,
app version and whether it was a first launch.

## Diagrams

### At a glance

```
QR scan (iPhone Camera) ─► https://<domain>/qr/<id>
   │
   ├─ app installed ─► Universal Link opens the app with the URL
   │                    ─► app fetches /api/links/<id>, posts "open"
   │
   ├─ not installed, App Clip card ─► App Clip runs (nothing installed yet)
   │     ─► fetches /api/links/<id>, shows the data
   │     ─► saves payload + new install_id in the App Group, posts "clip_open"
   │     └─ "Get the full app" (SKOverlay) ─► App Store ─► install
   │          └─ first launch: app reads the App Group
   │             ─► posts "install" with the same install_id
   │             ─► dashboard: this exact App Clip session led to this exact install
   │
   └─ not installed, no App Clip (card dismissed, or another scanner app)
         ─► landing page /qr/<id> logs "scan" ─► "Open in app" copies a qrdemo-v1 token
         └─ qrdemo:// fails ─► App Store ─► install
              └─ first launch: app reads the token (Allow Paste, or the Paste button)
                 ─► posts "install", clears the clipboard
```

### Every path from a scan to the app

```mermaid
flowchart TD
    scan["User scans the QR code"] --> scanner{"Scanned with?"}
    scanner -->|"In-app scanner"| inapp["App reads the code directly"]
    scanner -->|"iPhone Camera"| installed{"App installed?"}
    installed -->|"Yes"| ulink["Universal Link or qrdemo:// opens the app"]
    installed -->|"No"| clipcard{"App Clip card shown?"}
    clipcard -->|"Yes"| clip["App Clip runs: shows the data, saves it plus install_id in the App Group, sends clip_open"]
    clip --> store["User installs the full app (SKOverlay to App Store)"]
    store --> group["First launch reads the App Group, sends install with the same install_id"]
    clipcard -->|"No, or dismissed"| landing["Landing page /qr/id logs scan"]
    landing --> tap["User taps Open in app: page copies a qrdemo-v1 token"]
    tap --> appstore["App Store, then install"]
    appstore --> clipboard["First launch reads the clipboard token, or the Paste button if refused"]
    clipboard --> installevent["App sends install, clears the clipboard"]
    inapp --> open["App sends open"]
    ulink --> open
    group --> done["QR data in the app"]
    installevent --> done
    open --> done
```

### App Clip install, step by step

```mermaid
sequenceDiagram
    actor U as User
    participant C as iPhone Camera
    participant AC as App Clip
    participant G as App Group (shared storage)
    participant S as Link server
    participant W as Webhook subscribers
    participant A as Full app

    U->>C: Scan QR (https://domain/qr/poster-042)
    C->>AC: Open App Clip with the invocation URL
    AC->>S: GET /api/links/poster-042
    S-->>AC: src, cmp, med, ref, city
    AC->>G: Save payload + new install_id
    AC->>S: POST /api/events clip_open (install_id)
    S->>W: Signed webhook (X-QRDemo-Signature)
    AC->>U: Show data + "Get the full app"
    U->>A: Install from App Store, open
    A->>G: Read payload + install_id
    A->>S: POST /api/events install (same install_id)
    S->>W: Signed webhook
    Note over S: Dashboard: installs_from_clip +1 (exact match, no fingerprinting)
```

### System parts

```mermaid
flowchart LR
    subgraph Phone
        AC["App Clip<br/>AppClip/"]
        APP["Full app<br/>Sources/"]
        GRP[("App Group<br/>HandoffStore")]
        CB[("Clipboard<br/>qrdemo-v1 token")]
        AC -- "payload + install_id" --> GRP
        GRP -- "first launch" --> APP
        CB -- "fallback" --> APP
    end
    subgraph Server["Scripts/server.py"]
        LINKS["/api/links/id<br/>Server/links.json"]
        EVENTS["POST /api/events"]
        DB[("events.db<br/>SQLite")]
        DASH["/dashboard<br/>localhost only"]
        PAGE["/qr/id<br/>landing page"]
        EVENTS --> DB --> DASH
    end
    HOOKS["Webhook subscribers<br/>HMAC signed"]
    AC --> LINKS
    APP --> LINKS
    AC --> EVENTS
    APP --> EVENTS
    PAGE -- "copies token" --> CB
    EVENTS --> HOOKS
```

## How the install handoff works

iOS drops a link's data when the user goes through the App Store. There's no website
yet, so the Mac serves a landing page in its place:

1. The QR code points at the landing page: `http://<mac>:8000/?src=...`.
2. The user taps **Open in app**. The page copies `qrdemo-v1:<base64url>` to the
   clipboard, then opens `qrdemo://open?...`.
3. **App installed:** the link opens the app with the data. The link also carries
   `_h=1`, so the app clears the copied code without reading it.
4. **App not installed:** the page moves on to the App Store (a placeholder link for
   now).
5. **First launch after install:** the app reads the clipboard once. If it finds our
   code, it decodes it and clears the clipboard. Anything else on the clipboard is
   left alone. Codes older than 24 hours are ignored.
6. If iOS refuses the read (the user tapped "Don't Allow"), the app shows a system
   **Paste** button. Tapping it counts as permission, with no alert.

## Run it

```bash
brew install xcodegen   # once
xcodegen generate
open QRDeepLinkDemo.xcodeproj
```

Start the landing page and short-link server (`Scripts/server.py`). This also writes demo QR codes to `qr-codes/`:

```bash
Scripts/serve.sh
```

| QR code | Use it for |
|---|---|
| `qr-codes/phone-landing.png` | Scanning with an iPhone on the same Wi-Fi as the Mac (Camera app or in-app scanner) |
| `qr-codes/simulator-landing.png` | The simulator (localhost). Add it to Photos with `xcrun simctl addmedia booted qr-codes/simulator-landing.png` |
| `qr-codes/direct-app-link.png` | `qrdemo://` directly. Opens the app only when it's installed |
| `qr-codes/phone-short-link.png` | Short link `http://<Mac IP>:8000/qr/poster-042`. The QR holds only the ID |
| `qr-codes/simulator-short-link.png` | The same short link on localhost |

Make your own code: `swift Scripts/make_qr.swift "<text>" out.png`.

### Short links

A short QR code holds only an ID (`/qr/poster-042`). The data lives in
`Server/links.json`, so you can change a campaign without reprinting the code. The
server reads the file on every request, so edits apply without a restart.

- `GET /qr/<id>` serves the landing page, which fetches the data and carries on as before
  (the clipboard token holds the resolved data plus `id`).
- `GET /api/links/<id>` returns the data as JSON, or 404 for an unknown ID.
- The app resolves short links it scans or is opened with by calling `/api/links/<id>` on
  the link's own host. It only contacts hosts in `QR_LINK_HOSTS` (project.yml), plus
  localhost and private LAN addresses in debug builds.

### Universal Links (needs a paid team and a domain)

With Universal Links, scanning `https://<domain>/qr/<id>` opens the installed app
directly, and Safari's "address is invalid" error goes away. The app already handles
these links; you only need to switch them on:

1. Host `Scripts/server.py` (or the same routes) on HTTPS at your domain.
2. In `Web/.well-known/apple-app-site-association`, replace `TEAMID` with your team ID.
   Check it's served as JSON with no redirect:
   `curl -i https://<domain>/.well-known/apple-app-site-association`.
3. In `Sources/App/QRDeepLinkDemo.entitlements`, replace `go.example.com` with your domain.
4. In `project.yml`, set `QR_LINK_HOSTS` to your domain and uncomment
   `CODE_SIGN_ENTITLEMENTS`. Run `xcodegen generate`.
5. Set your paid team in Xcode and run on the phone. Generate a QR for
   `https://<domain>/qr/poster-042` and scan it with the Camera app.

The entitlement stays off by default because a free Personal Team can't sign it.
Apple fetches the file through its CDN, so changes can take a while to reach devices;
for testing, `applinks:<domain>?mode=developer` plus Settings > Developer > Associated
Domains Development fetches it directly.

### On an iPhone (both scanners)

1. In Xcode, select your Personal Team under Signing and run on the phone.
2. **iPhone Camera app:** point it at `phone-landing.png` on the Mac screen. Tap the
   banner, then **Open in app**.
3. **In-app scanner:** tap **Scan with camera** and point it at any of the codes.
4. **Install path:** delete the app. Scan `phone-landing.png` with the Camera app and
   tap **Open in app**; Safari shows an error, then tries the App Store. Reinstall
   from Xcode, open the app, and tap **Allow Paste**.

### On the simulator

- Deep link: `xcrun simctl openurl booted "qrdemo://open?src=flyer&cmp=winter"`
- Photo scan: add the code to Photos (above), then tap **Scan from photo**.
- Install path: uninstall the app. Open the localhost link from `serve.sh` in Safari
  and tap **Open in app**. Then install and launch from Xcode.
- The camera scanner needs a real device.
- The iOS 27.2 simulator can't show the "Allow Paste" alert
  (`CFUserNotification authorization failure` in the logs), so the read is refused and
  the app shows the Paste button. A real iPhone shows the alert.
- **Simulate fresh install** in the Debug section replays the first-launch check.

## App Clip, events, webhooks and dashboard

The native alternative to AppsFlyer. The App Clip moves capture into the app at scan time,
before install, and hands the data to the full app through an App Group, so every install
is matched exactly by a random install ID. No fingerprinting.

```
QR scan ─► App Clip card ─► App Clip (in-app): shows the QR data, saves it + install_id
                             in the App Group, sends clip_open, shows "Get the full app"
        └► full app first launch reads the App Group, sends install with the same install_id
```

| Event | Sent by | When |
|---|---|---|
| `scan` | server | the landing page `/qr/<id>` is loaded (browser path) |
| `clip_open` | App Clip | the App Clip opens from a QR |
| `install` | full app | first launch, from the App Clip handoff or the clipboard token |
| `open` | full app | a link or scan opens the installed app |
| `signup` | (reserved) | for your own sign-up flow |

The app only reports to trusted hosts (`QR_LINK_HOSTS`, plus localhost and LAN addresses
in debug builds). Events carry the link ID, install ID, channel, device model, OS and app
version. No IP addresses or personal data are stored.

**Server** (`Scripts/server.py`, started by `serve.sh`):

- `POST /api/events` validates and stores events in `Server/events.db` (SQLite).
- Each event is POSTed to every webhook in `Server/webhooks.json`, signed with
  `X-QRDemo-Signature: sha256=<HMAC of the body>`. One attempt, no retry queue.
- `http://localhost:8000/dashboard` shows scans, App Clip opens, installs, installs from
  the App Clip (exact matches), opens and the latest events. It answers only on the Mac
  itself.
- Try a subscriber: `Scripts/webhook_receiver.py 9000 demo-secret` prints each event and
  whether its signature checks out.

**Build with the App Clip** (paid Apple team needed):

```bash
xcodegen generate --spec project-appclip.yml
```

1. Replace `go.example.com` in `Sources/App/QRDeepLinkDemo.entitlements`,
   `AppClip/QRDemoClip.entitlements` and `QR_LINK_HOSTS` (both specs) with your domain,
   and `TEAMID` in `Web/.well-known/apple-app-site-association`.
2. Register the App Group `group.com.rajatslakhina.QRDeepLinkDemo` for your team.
3. Run on the phone. To test before release: Settings > Developer > Local Experiences,
   register `https://<domain>/qr/` for the App Clip bundle ID, then scan the QR.
4. In production, set up the App Clip experience in App Store Connect.

`project.yml` alone builds without the App Clip, so a free Personal Team keeps working.
In Xcode you can set an App Clip URL on the clip scheme (`_XCAppClipURL`); debug builds
also read it at launch.

**When capture misses:** the user dismisses the App Clip card (only the browser `scan`
exists, and the landing page plus clipboard is the fallback); a third-party scanner opens
the browser (the page shows the App Clip banner); or the full app is opened after iOS has
removed the App Clip's data.

## Tests

```bash
xcodebuild test -project QRDeepLinkDemo.xcodeproj -scheme QRDeepLinkDemo \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -derivedDataPath /tmp/qrdemo-dd
```

35 Swift tests cover the payload parser and its limits, the token format shared with
`Web/index.html`, expiry, read-and-clear, the refused-read fallback, photo decoding, short
links, the App Group handoff, event requests and the first-launch install event.

Server tests (events, validation, webhook signatures, dashboard access, matching):

```bash
python3 -m unittest Server/test_server.py
```

## Limits (POC)

- Universal Links are wired up but off until you have a paid team and an HTTPS domain
  (see above). Until then Safari shows "address is invalid" before the App Store
  redirect when the app isn't installed.
- The short-link server is a demo: no auth, no analytics, links in a JSON file.
- Between the copy and the app launch, the code sits on the clipboard, encoded but
  readable. That's why the QR carries no personal data.
- The App Store URL in `Web/index.html` is a placeholder.
- On plain http (phone on the LAN), the page copies with `execCommand("copy")` because
  `navigator.clipboard` needs https.

## Production path

Host the server on a real domain and switch on Universal Links. Keep the clipboard as
the deferred path (it's deterministic; matching installs to clicks by IP and device
details is fingerprinting, which App Store rules ban). Add App Store campaign tokens
(`ct=`) to the store link for install counts in App Store Connect.
