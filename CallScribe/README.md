# CallScribe: record iPhone calls, transcribe them, save to Google Drive

CallScribe records your phone calls (incoming or outgoing), turns them into
transcripts, and saves both the audio and a Google Doc transcript to a
**Call Recordings** folder in your Google Drive.

## How it records without an announcement

iOS doesn't let any app capture the audio of a regular phone call. iPhone's
own call recording plays a notice to everyone on the call. CallScribe uses the
same method as apps like TapeACall and Rev Call Recorder instead:

1. You have a **recording line**: a Twilio phone number that answers, says
   "Ready." to you, then records silently.
2. CallScribe calls that line, and you **merge** it into your call with the
   iPhone's own *Add Call* / *Merge Calls* buttons.
3. Twilio records the merged call. There's no beep, music or announcement,
   and the "Ready." plays before anyone else is connected.
4. When you hang up and open CallScribe, it downloads the recording,
   transcribes it, and uploads the MP3 and a Google Doc to Drive.

> **Recording laws.** Recording a call you're on with only your own consent
> is legal under US federal law and in most states. About a dozen states
> (including California, Florida, Illinois, Maryland, Massachusetts,
> Montana, New Hampshire, Pennsylvania and Washington), and many other
> countries, require **everyone** on the call to agree. You're responsible
> for following the law where you and the other person are.

## What it costs

| Item | Cost |
|---|---|
| Twilio phone number | about $1.15/month |
| Recorded call time (incoming minutes + recording) | roughly 1–1.5¢ per minute |
| On-device transcription (Apple) | free |
| Gemini transcription (optional) | free tier, or a few cents per call on paid |
| Google Drive | free (uses your Drive storage) |
| Installing on your iPhone | free with an Apple ID (reinstall every 7 days), or $99/year Apple Developer account (lasts a year) |

## Setup (about 30 minutes, once)

You need a Mac with Xcode to install the app on your iPhone.

### 1. Make the recording line (Twilio, ~10 min)

1. Sign up at [twilio.com](https://www.twilio.com) and **upgrade the account**
   by adding a balance (e.g. $20). Trial accounts play a "trial account"
   message and need a key press before the line answers, which breaks merging.
2. **Buy a number:** Phone Numbers → Manage → Buy a number. Pick a local
   number with *Voice*.
3. **Create the function:** Functions and Assets → Services → *Create
   Service* (name it `callscribe`) → *Add* → *Add Function*, path
   `/record-line`. Paste in everything from
   [`twilio/record-line.js`](twilio/record-line.js) and save. Leave the
   function's visibility as *Protected*.
4. In the same service, open **Environment Variables** and add
   `ALLOWED_CALLERS` = your cell number in `+1XXXXXXXXXX` form. Anyone else who
   calls the line is rejected. Then click **Deploy All**.
5. **Connect the number:** Phone Numbers → Active numbers → your number →
   *Voice Configuration* → "A call comes in": **Function** → service
   `callscribe` → environment `ui` → function `/record-line` → **Save**.
6. **Create an API key:** Account → API keys & tokens → *Create API key*
   (Standard). Copy the **SID** (starts with `SK`) and the **Secret**. The
   secret is only shown once. Also copy your **Account SID** (starts with
   `AC`) from the Console home page.
7. **Test it:** call your Twilio number from your iPhone. You should hear
   "Ready." and then silence. Say something, hang up, and check Monitor →
   Call recordings in the Twilio Console.

### 2. Let the app save to Google Drive (Google Cloud, ~10 min)

1. Go to [console.cloud.google.com](https://console.cloud.google.com) and
   create a project (e.g. "CallScribe").
2. APIs & Services → Library → search **Google Drive API** → **Enable**.
3. Google Auth Platform (or "OAuth consent screen") → **Get started**. Fill
   in the app name and your email, choose **External**, and finish.
4. **Audience:** click **Publish app** so it's "In production". CallScribe
   only uses the `drive.file` permission, which doesn't need Google review.
   If you stay in "Testing", add yourself as a test user and expect to sign in
   again every 7 days.
5. **Clients → Create client** → Application type **iOS** → Bundle ID: the
   same one you'll use in Xcode (step 3, e.g. `com.yourname.callscribe`) →
   **Create**. Copy the **Client ID** (ends in `.apps.googleusercontent.com`).

### 3. Install the app on your iPhone (Xcode, ~10 min)

1. On your Mac, install Xcode from the App Store, then clone this repo.
2. Open `CallScribe/CallScribe.xcodeproj`. If it isn't there, run
   `brew install xcodegen && cd CallScribe && xcodegen` first.
3. Select the **CallScribe** target → **Signing & Capabilities**:
   - **Team:** your Apple ID (add it under Xcode → Settings → Accounts).
   - **Bundle Identifier:** change `com.example.callscribe` to something
     unique, like `com.yourname.callscribe`. It must match the Google client
     from step 2.5.
4. Plug in your iPhone and pick it as the run destination. On the iPhone,
   turn on Settings → Privacy & Security → **Developer Mode** if asked.
5. Press **Run** (▶). The first time, trust the developer on the iPhone in
   Settings → General → VPN & Device Management.

### 4. Fill in the app's Settings (gear icon)

- **Recording line:** your Twilio number, Account SID, API key SID and
  secret. Tap **Test Connection**.
- **Transcription:**
  - **This iPhone** (default): Apple's speech recognition. Private and free,
    but it doesn't label who is speaking.
  - **Gemini:** labels speakers by name and adds a summary and action items.
    Paste a key from [aistudio.google.com/apikey](https://aistudio.google.com/apikey).
    The audio is sent to Google, and on the free tier Google may use it to
    improve its products.
- **Google Drive:** paste the Client ID, tap **Sign In with Google**, and
  allow access.
- Optionally turn on **Delete from Twilio after saving to Drive**.

## Recording a call

**Calling someone:**
1. Open CallScribe → **Record a Call** → (optional) type who it's with →
   **Connect Recording Line**, then confirm the call.
2. When you hear "Ready.", tap **Add Call** and dial the person.
3. When they answer, tap **Merge Calls**. You're recording.

**A call you're already on (including incoming calls):**
1. Leave the Phone app (swipe up), open CallScribe → **Record a Call** →
   **Call in progress** → **Connect Recording Line**. Your call goes on hold
   for a moment.
2. When you hear "Ready.", tap **Merge Calls**.

When you hang up, open CallScribe. The call appears within a few seconds,
then it's downloaded, transcribed and saved to Drive. Keep the app open while
it works. A long call can take a minute or two on the phone.

In Drive you'll get, per call:
- `Call 2026-11-28 14.05 – Name.mp3`
- `Call 2026-11-28 14.05 – Name – Transcript` (a Google Doc)

## Troubleshooting

| Problem | Fix |
|---|---|
| No **Merge Calls** button | Your plan needs 3-way calling. Most US carriers include it. Some prepaid plans and Wi-Fi calling don't. |
| You hear a "trial account" message | Upgrade the Twilio account (setup step 1.1). |
| The line hangs up right away | Check `ALLOWED_CALLERS` exactly matches your number in `+1…` form, and that you clicked **Deploy All**. |
| Recording is only silence | The line wasn't merged. Tap **Merge Calls** after the other person answers. |
| Google sign-in error "invalid_request" or "redirect_uri_mismatch" | The Client ID must be an **iOS** client. Copy it again with no spaces. |
| Google sign-in says the app isn't verified, or asks again every week | Publish the app (setup step 2.4). |
| "Speech recognition is off" | iPhone Settings → Apps → CallScribe → turn on Speech Recognition. |
| A call shows **Failed** | Tap it → **Try Again**. Failures from leaving the app mid-transcription are retried automatically when you come back. |

## How the code is organized

```
CallScribe/
├── project.yml              XcodeGen spec (CI generates CallScribe.xcodeproj from it)
├── twilio/record-line.js    Twilio Function: the silent recording line
└── CallScribe/
    ├── App/                 App entry point
    ├── Model/               CallRecord, settings
    ├── Library/             CallLibrary: Twilio → transcript → Drive pipeline
    ├── Services/            Twilio, Google sign-in, Drive, Apple speech, Gemini, Doc builder
    └── Views/               Call list, call detail, record screen, settings
```

There's no server of your own and no third-party SDK. Secrets (Twilio
secret, Gemini key, Google sign-in) are kept in the iPhone's Keychain. The
`CallScribe iOS build` GitHub Action compiles the app on every change.
