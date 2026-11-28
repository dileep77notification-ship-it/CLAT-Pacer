# Online Parent Dashboard: one-time setup

The app has a Parent Dashboard built in (family icon on Home). This guide turns
on the **online** version: the student's app copies its progress to your own
free Firebase project, and you open a web page from your phone or laptop to
see it.

Everything here is on Firebase's free **Spark** plan. No card is needed.

You do this once, on the Windows PC you build the app on. It takes 15–20 minutes.

---

## 1. Create the Firebase project (in the browser)

1. Go to <https://console.firebase.google.com> and sign in with a Google account.
2. **Create a project**. Name it something like `clat-pacer-family`. You can switch Google Analytics off.
   Note the **project ID** it shows (for example `clat-pacer-family` or `clat-pacer-family-1a2b3`). The dashboard
   address will be `https://<project-id>.web.app`.
3. Left menu, **Build → Authentication → Get started → Sign-in method → Email/Password → Enable → Save**.
4. Left menu, **Build → Firestore Database → Create database**.
   - Location: `asia-south1 (Mumbai)`. This can't be changed later.
   - Start in **production mode**. The repo's `firestore.rules` replaces the default rules in step 4.

## 2. Install the tools (once per PC)

In PowerShell:

```powershell
# Node.js LTS, if you don't have it: https://nodejs.org (then reopen PowerShell)
npm install -g firebase-tools
firebase login

dart pub global activate flutterfire_cli
# If `flutterfire` is "not recognized", add this folder to PATH and reopen PowerShell:
#   %LOCALAPPDATA%\Pub\Cache\bin
```

## 3. Connect the app to your project

From the repo folder (`C:\dev\personal\CLAT-Pacer`):

```powershell
flutterfire configure --project=<project-id> --platforms=android,web,windows
firebase use --add <project-id>
```

`flutterfire configure` regenerates `lib/firebase_options.dart`, which is a placeholder until you run it. It also adds
`android/app/google-services.json` and the Google Services Gradle plugin. Commit these changes. The keys in them
identify your project and aren't secrets: access is controlled by sign-in and by `firestore.rules`.

## 4. Deploy the security rules and the dashboard

```powershell
firebase deploy --only firestore:rules

flutter build web -t lib/main_parent_web.dart --release
firebase deploy --only hosting
```

The last command prints the address, `https://<project-id>.web.app`. Re-run the two
`build web` / `deploy --only hosting` lines whenever the dashboard code changes.

> `lib/main_parent_web.dart` is a small separate web app that only holds the dashboard. The student app is not
> published to the web.

## 5. Turn on sync on the student's phone

1. Build and install the app as usual (`flutter build apk --release`, or `flutter run`).
2. On the phone, go to **Settings → Parent dashboard sync**.
3. Enter **your** email and a password, then tap **Create account**. That's the family account.
4. The app syncs immediately, and again every time it goes to the background (at most every 5 minutes).

## 6. Open the dashboard

Open `https://<project-id>.web.app` on your phone or laptop and sign in with the same email and password.
Tip: on Android Chrome, use **⋮ → Add to Home screen** to get an app-like icon.

---

## How it works / FAQ

**What is stored online?** Exactly what the in-app dashboard shows: minutes in the app per day, practice and
mock scores, Daily Sprint scores and reading speed, and per-topic right/wrong counts for the last 180 days. No
questions, passages, answers or the Sarvam API key are uploaded.

**Who can see it?** Only someone signed in to the family account. `firestore.rules` lets each account read and
write only `families/<its own id>/...`.

**Several devices?** Sign each student device in to the same family account. The dashboard adds them together.
This covers the Windows build too.

**Free tier limits?** Spark allows 20,000 writes and 50,000 reads per day, plus 10 GB of hosting transfer per month.
One student syncing a few dozen times a day uses well under 1%.

**Forgot the password?** Firebase console → Authentication → Users → ⋮ → Reset password.

**Stop syncing?** On the phone, go to Settings → Parent dashboard sync → Sign out. To delete the data online,
open Firebase console → Firestore → `families` → your account's ID → `devices`, and delete **every document inside
`devices`** (one per student device). Deleting only the `families/<id>` entry does not remove what's nested under it.
To remove the account too, go to Authentication → Users → ⋮ → Delete account.

**Testing locally without a real project** (developers):

```bash
firebase emulators:start --only auth,firestore --project demo-clat
flutter run -d chrome -t lib/main_parent_web.dart --dart-define=FIREBASE_EMULATOR_HOST=localhost
```

This needs a `firebase_options.dart` with any web values, for example from `flutterfire configure` on a scratch project.
