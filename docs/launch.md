# Launch: from here to the App Store

The plan for getting Tusk to the public App Store, and where it stands. Tick items off as they land, and update "Where things stand" when something changes. `docs/decisions.md` says why the code is built the way it is.

## Where things stand (2026-12-11)

- **The app works offline (2026-12-10).** Takes are transcribed on the phone by a Swift port of the server's transcriber, which scores the same on every fragment. Captures live on the phone and are backed up to the server when it is reachable (`docs/decisions.md`). Not yet tried on a real phone: how long a 30-second take takes to read on older iPhones.
- **The app works end to end against a laptop server.** You record with a four-snap count-in and see the notes on a staff, shaded by confidence. Tapping a note shows alternatives. You can play it back, export MIDI, see the key on a circle of fifths, and keep, name or trash captures in Files. No account is needed (2026-12-11): signing in only adds a backup to the server, and moves the captures already on the phone into the account.
- **Transcriber:** 50.4% note accuracy over the 30 fragments (47.4% on the held-out half), and the key right on 18 of 29 (the bar is 25 of 30). See "Transcriber quality" below.
- **The server is deployed (2026-12-11)** on Cloud Run (project `tusk-music`) at `https://tusk-api-mgk7ptee4a-uk.a.run.app`, with its database on Neon (Postgres 18). CI deploys every push to `main`. The app points at it, with its own bundle ID and Firebase app. Not yet done: trying it on a real phone.

## 1. Stand up the backend

Needs your accounts: Google Cloud/Firebase, Neon and GitHub. Follow the README's "Deploy it". If something fails the first time:

- **`setup-gcp.sh` is not idempotent.** Run again, it stops at the first resource that already exists. Finish the remaining steps by hand, or comment out the ones that are done.
- **A permission error in the `deploy` job** names the missing permission. Grant it to `tusk-deployer` and add the grant to `setup-gcp.sh`, so the script stays the true record.
- **Only `main` can deploy.** The sign-in is limited to pushes to `main` of `NikolaiSie/TuskMusic`. A renamed repo needs the provider's attribute condition updated.

- [x] Firebase project, billing linked, Email/Password and Google sign-in turned on
- [x] Neon project (Postgres 18, AWS `us-east-1`): `tusk-music-database`
- [x] `scripts/setup-gcp.sh` run, and the three GitHub variables set
- [x] First deploy from `main` succeeds
- [x] `curl <url>/health` returns `{"status":"ok"}`, and `curl <url>/api/captures` returns 401
- [x] `APIConfig.deployed` set to the service URL
- [ ] A signed-in phone build records, and its captures reach the server
- [ ] Budget alert on the billing account
- [x] Artifact Registry keeps only the five newest server images (set by `setup-gcp.sh`; each is about 0.6 GB)

## 2. The app's identity

In the Xcode project's build settings: a change to `ios/Elephant.xcodeproj`, so make it in Xcode and commit the result.

- [ ] Apple Developer Program membership ($99 a year), and the team chosen under *Signing & Capabilities*
- [x] `PRODUCT_BUNDLE_IDENTIFIER`: `com.nikolaisie.tuskmusic`, and `com.nikolaisie.tuskmusic.tests` for the tests. Registered as an iOS app in Firebase project `tusk-music`; its `GoogleService-Info.plist` goes in `ios/Elephant/` (gitignored).
- [x] `GOOGLE_URL_SCHEME` set to the new Firebase app's `REVERSED_CLIENT_ID`
- [x] `MARKETING_VERSION` 1.0.0. `CURRENT_PROJECT_VERSION` goes up with every upload.
- [x] `ITSAppUsesNonExemptEncryption = NO` in `Elephant-Info.plist`. The app uses only HTTPS, and this stops the encryption question on every upload.
- [x] The app's own privacy manifest, `ios/Elephant/PrivacyInfo.xcprivacy`: no tracking, no required-reason APIs, and the data types below. Keep it in step with the App Privacy answers.
- [ ] An App Store Connect record. The display name is already `Tusk`, but the store name must be unique, so check whether you need something like "Tusk: Hum to Notes". Text to paste in is drafted in `docs/app-store-listing.md`.

Leave the `Elephant` names in the code (project, target, folders, `ELEPHANT_` variables). Users never see them, and renaming them in the project file is risky.

## 3. Code that App Review requires

Each item is a normal change, with tests: pytest for the server, Swift Testing for logic that isn't a view.

### Account deletion (Guideline 5.1.1(v))

The app creates accounts, so it must let people delete them, in the app.

- [x] **Server: `DELETE /api/me`**, returning 204. It deletes every capture (and its notes) and every event belonging to the owner. That's an API change, so run `make openapi`.
  - SQLite doesn't enforce foreign keys here (no `PRAGMA foreign_keys`), so a bulk `delete(Capture)` would leave orphaned notes on a laptop. Delete notes explicitly, or delete captures through the session so the ORM cascade runs.
  - A test should show that another owner's data survives.
- [x] **App: "Delete Account"** next to "Sign Out" (`ios/Elephant/Files/FilesView.swift`), behind a confirmation that says recordings are deleted too.
  1. Call the server first, then `Auth.auth().currentUser?.delete()`. That order means a failure never leaves data behind with no account able to delete it.
  2. On `AuthErrorCode.requiresRecentLogin`, ask the person to sign in again and retry. (Done by signing them out with a message; the server step is safe to repeat.) The phone's own copy is deleted after the server's.
  3. Then sign out.
  4. Add `APIClient` tests like the existing ones.

### Sign in with Apple (Guideline 4.8)

The app offers Google sign-in, so it must also offer a privacy-focused option. Sign in with Apple is the usual one. Removing the Google button instead is also compliant.

- [ ] Turn on the Apple provider in Firebase *Authentication*, and add the *Sign in with Apple* capability in Xcode. That adds an entitlements file and changes the project file.
- [ ] Add `Login.signInWithApple()`:
  1. Request with `ASAuthorizationAppleIDProvider`, using a random nonce whose SHA-256 is sent with the request.
  2. Build the credential with `OAuthProvider.appleCredential(withIDToken:rawNonce:fullName:)`.
  3. Sign in with Firebase.
  4. Add the button to `SignInView`, above Google.
  The server needs no change, because it still gets Firebase ID tokens.
- [ ] When deleting an account that signed in with Apple, revoke its Apple token: `Auth.auth().revokeToken(withAuthorizationCode:)`, which needs a fresh Apple authorization. Apple requires this.

### Privacy policy, support page and privacy labels

- [x] **A privacy policy at a public URL,** linked from `SignInView` and the account menu, and entered in App Store Connect. It is `<server>/privacy` (`server/app/templates/privacy.html`); bump `POLICY_UPDATED` in `routes/legal.py` when it changes. Still to do: enter the URL in App Store Connect. It covers:
  - what is collected (below)
  - that recordings are kept on the phone, and backed up to the server when online, where they are also used to improve the transcriber
  - who processes the data: Google Cloud and Firebase, and Neon
  - that there are no ads, no tracking and no selling
  - how long data is kept
  - that deleting the account deletes everything
- [x] **A support URL** (a page with a contact address is enough): `<server>/support`.
- [ ] **The contact address** both pages give: `gh variable set CONTACT_EMAIL --body <address>`, then a deploy. Until then they point to the App Store listing.
  - The cheapest place for both pages is the server itself: two Jinja templates like `analytics.html`, on routes with `include_in_schema=False` so the API contract doesn't change.
  - GitHub Pages works too.
- [x] **No account needed (Guideline 5.1.1).** Everything works without signing in, because nothing the app does needs the server. Signing in only adds the backup. Without an account nothing is sent, analytics included.
- [ ] **App Privacy answers in App Store Connect.** All of this is collected only from people who sign in, is linked to the user, and none of it is used for tracking.
  - **Contact Info › Email Address** (the account): App Functionality
  - **Identifiers › User ID** (the Firebase user ID): App Functionality
  - **User Content › Audio Data** (recordings) and **Other User Content** (notes, names, corrected keys): App Functionality
  - **Usage Data › Product Interaction**: Analytics. These are the events in `ios/Elephant/Services/Analytics.swift`:
    - `app_opened`
    - `capture_started`
    - `capture_transcribed` (seconds, snaps)
    - `capture_failed` (reason: network or phone)
    - `capture_kept`
    - `capture_trashed`
    - `note_tapped` (confidence rounded to 0.1)
    - `midi_exported`
  - Check the Firebase and Google Sign-In privacy manifests for anything they add.

### For the reviewer

- [ ] A demo email-and-password account with a couple of captures already in it, entered under *App Review Information*. The app works without it, but it lets the reviewer see backup without making an account.
- [ ] Review notes that say how capture works: "Snap your fingers four times at the tempo you'll hum, then hum one phrase." The app says this too, but a reviewer who hums without snapping gets no tempo. Drafted in `docs/app-store-listing.md`.

## 4. Before submitting

- [ ] TestFlight, internal testers first: several phones and several voices. Record takes in the app and check the levels, because the silence floor is fixed at -50 dBFS and was set on Voice Memos recordings.
- [ ] Airplane mode: record, keep, rename and re-key captures, then go back online and see them arrive on the server.
- [ ] How long a 30-second take takes to read on the oldest iPhone iOS 18 supports. The Viterbi step is the slow part.
- [ ] A cold start on cellular data: the first backup after the server has been idle should not time out. URLSession waits 60 s by default.
- [ ] Screenshots for the 6.9" iPhone size, a description, keywords, the Music category, the age rating and the copyright line.
- [ ] Submit for review.

## 5. Worth doing, not required

- **A per-user upload limit.** A public app can be made to transcribe and store a lot. `--max-instances 3` caps the compute bill but not database growth.
- **A copy of the database outside Neon.** The free plan's restore window is short. A scheduled GitHub Actions job could `pg_dump` to Cloud Storage. The dump holds people's voices, so keep it private.
- **Watch Neon's 0.5 GB.** Then move `audio` to Cloud Storage or pay for Neon.
- **Use `--min-instances 1`** if cold starts hurt, at a few dollars a month.

## Transcriber quality

This is the product's core, and it decides whether people keep the app. `make eval` scores notes and `eval/score_key.py` scores keys. The phone has its own copy of the transcriber, scored by `make ios-eval`: every change is made in both, and both scores must move together. Never tune the transcriber on a fragment and then report its score on that same fragment as progress (`eval/fragments/README.md`).

**Tuning and held-out halves.** Tune only on the odd-numbered fragments (`eval/score.py --split tune`) and judge the change on the even-numbered ones (`--split held`), which stay out of tuning.

| Change (date) | Tune half | Held-out half | All 30 |
| --- | --- | --- | --- |
| Before (2026-12-08) | 47.9% | 44.5% | 46.2% |
| Out-of-key notes go to the in-key neighbor they lean toward (2026-12-11) | 53.3% | 47.4% | 50.4% |

What is known to be wrong, largest first. This is a breakdown of the misses on the tuning half (2026-12-11), not a guess:

1. **A semitone off, at the right moment** (about 50 of 134 misses before the key fix). Three in four lean toward the right note, which is what the key fix uses. The rest sit in the key but are wrong, or come from a wrong key.
2. **The right pitch, 0.25 to 1 beat off** (about 35). Mostly the singer drifting from their own snaps, which the truth doesn't follow: it is written on the beat. Fitting a tempo drift per fragment barely helps. A second set of onsets placed as sung would separate the singer's timing from the transcriber's hearing.
3. **Two or more semitones off, or an octave** (about 30).
4. **A repeated note hummed without a break is heard as one.** Rarer than it looked: on "mm" the level doesn't dip at the seam any more than in the middle of a held note (median under 1 dB either way), so the level can't find it. It needs another cue, such as the spectrum changing as a consonant restarts.
5. **Uneven count-ins lose whole takes.** Greensleeves has no tempo at all.
6. **The key is wrong where notes are missing.** It improves as the notes do.
7. **All 30 fragments are one singer, recorded in Voice Memos and checked by one listener.** More singers, takes recorded in the app, and a second listener would make the score mean more. The held-out half is getting familiar too: record ten new fragments before the next big round of tuning.

The course repo's `docs/capture-on-real-hums.md` has the full measurements, per fragment.
