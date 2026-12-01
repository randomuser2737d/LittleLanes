# Launching Little Lanes on Google Play (TWA)

A Trusted Web Activity (TWA) wraps the hosted PWA in a thin Android app that shows it full screen in Chrome, with no address bar. The game stays on the web; updating the site updates the app.

Site: https://randomuser2737d.github.io/LittleLanes/

## 0. Things to know before you start
- **Digital Asset Links must live at the ORIGIN root**: `https://randomuser2737d.github.io/.well-known/assetlinks.json`. Little Lanes is served from the sub-path `/LittleLanes/`, and Android only checks the root of the host. A GitHub Pages *project* site cannot serve that path. Fix (pick one):
  1. Create a repo named exactly `randomuser2737d.github.io` (the user site) and put `.well-known/assetlinks.json` there. Add an empty `.nojekyll` file too, or Jekyll will hide the `.well-known` folder.
  2. Better long term: use a custom domain (for example `littlelanes.example`) pointing at the project site, so the game lives at the domain root. Then `.well-known/assetlinks.json` in this folder is served in the right place.
- Without a verified assetlinks file the app still works but shows a Chrome address bar strip at the top (it falls back to a Custom Tab). Play reviewers dislike this.
- `manifest.json` uses relative `start_url`/`scope` (`./`), which is correct for a sub-path. If you move to a domain root nothing needs to change.
- Google Play needs a one-time US$25 developer account (personal accounts created after Nov 2023 have had to run a closed test with 12+ testers for 14 days before production; check the current rule in Play Console).

## 1. Choose a package id
Reverse-domain, lowercase, permanent. Example: `io.github.randomuser2737d.littlelanes`. You cannot change it after publishing. Put it in the Bubblewrap/PWABuilder form, and in `assetlinks.json` in place of `REPLACE_WITH_PACKAGE_ID`.

## 2a. Build with Bubblewrap (command line)
Needs Node 18+ and it will download the JDK and Android SDK for you the first time.
```
npm i -g @bubblewrap/cli
mkdir littlelanes-twa && cd littlelanes-twa
bubblewrap init --manifest=https://randomuser2737d.github.io/LittleLanes/manifest.json
```
Answer the prompts: package id (above), app name "Little Lanes", launcher name "Little Lanes", display mode `standalone`, status bar/theme color `#eef2ef`, start URL `/LittleLanes/`, enable "Play Billing"= No, "Location delegation"= No, notifications= No. Let it create a signing key (keep `android.keystore` and its passwords backed up. If you lose it you cannot update the app unless you use Play App Signing, see below).
```
bubblewrap build
```
Output: `app-release-bundle.aab` (upload this to Play) and `app-release-signed.apk` (for testing on a phone: `bubblewrap install`).

## 2b. Or build with PWABuilder (no command line)
1. Go to https://www.pwabuilder.com, enter the site URL, click Start.
2. Package for stores -> Android -> fill in package id, app name, version 1 / 1.0.0, signing key "New" (download and keep the zip safe).
3. Download the zip: it contains the `.aab`, a signing key and an `assetlinks.json` with the fingerprint already filled in.

## 3. Get the SHA-256 fingerprint into assetlinks.json
There can be more than one fingerprint. Add all of them to the array in `.well-known/assetlinks.json`:
1. **Play App Signing key** (the one users' phones actually see): Play Console -> your app -> Test and release -> Setup -> **App signing** -> "App signing key certificate" -> copy the **SHA-256**. (Available after you upload the first bundle.)
2. **Upload key** (if you also want local test installs of your own signed build to verify): `bubblewrap fingerprint` or `keytool -list -v -keystore android.keystore -alias android` and copy the `SHA256:` line.
Format is uppercase hex pairs with colons: `AB:CD:...` (32 pairs).
Replace the placeholders in `.well-known/assetlinks.json`, publish it at the origin root (see section 0), then check it loads in a browser and passes: https://developers.google.com/digital-asset-links/tools/generator (or `https://digitalassetlinks.googleapis.com/v1/statements:list?source.web.site=https://randomuser2737d.github.io&relation=delegate_permission/common.handle_all_urls`).

## 4. Play Console listing
Create app -> "Little Lanes", language English, **Game**, **Free**.
- **Store listing**: copy text from `store-assets/listing.md`. Upload: icon `icon-512.png` (512x512), feature graphic `store-assets/feature-graphic.png` (1024x500), phone screenshots `store-assets/0*.png` (2 to 8 required, 1080x1920 here).
- **Category**: Puzzle. Tags: Puzzle, Casual, Simulation.
- **Contact details**: a support email (public) and the website.
- **Privacy policy URL**: `https://randomuser2737d.github.io/LittleLanes/privacy-policy.html`. First replace `REPLACE_WITH_CONTACT_EMAIL` and `REPLACE_WITH_DATE` in that file and publish it. The URL must be public and not a PDF.
- **App access**: all of the game works without login. State that no credentials are needed.
- **Ads**: No ads. **In-app purchases**: none.

## 5. Content rating (IARC questionnaire)
Play Console -> Policy -> App content -> Content rating. Category: Game. Answer honestly:
- Violence/blood/sexual/language/drugs/gambling: none. Cars never crash into people. The game ends when crates pile up.
- **Users can interact / communicate: YES**, but only with fixed phrases and emoji chosen from a list. No free text, no images, no voice, no location sharing.
- Shares user location: No. Digital purchases: No.
Expected result: roughly Everyone / PEGI 3, with the "users interact" notice.

## 6. Kids and families notes
- **Target audience**: if you choose any age group under 13 (including "5 and under" through "9-12") you enter the **Designed for Families / Families Policy** program. Requirements that matter for this game:
  - No ads or ad SDKs (none here), no analytics identifiers sent from children (none here).
  - Any in-app chat must be safe. The fixed-phrase chat is a strong point; say so in the Data safety form and in the listing. Players can block others.
  - Privacy policy must cover children (the provided one does).
  - Only use Families-certified services (Supabase is a backend, not an SDK in the app; no Android SDKs are bundled in a TWA).
  - No requests for personal info. The game asks only for a nickname. The warning in the game and policy tells kids not to use their real name.
- If you target **13+ or all ages including adults**, you avoid the strictest Families rules, but a mixed audience that is "appealing to children" still must meet them. Easiest honest path: declare ages 9-12 and 13+ and follow Families policy.
- **Data safety form** (App content -> Data safety). Suggested answers, matching `privacy-policy.html`:
  - Collects: *Personal info -> name/user IDs* (nickname, random account ID, friend code), *Personal info -> email address* (optional parent email), *App activity -> in-game actions / other user-generated content* (scores, progress, fixed-phrase messages), *Device or other IDs* (device label only, no advertising ID).
  - Purpose: App functionality and account management only. Not for advertising, analytics or personalization.
  - Shared with third parties: No (Supabase acts as our processor).
  - Encrypted in transit: Yes. Users can request deletion: Yes.
- **Account deletion** (Play policy for apps with accounts): you need a way to request deletion, plus a web URL for it. The game has an in-app "Delete my account" button (menu → Sign-in and devices; needs supabase-v60.sql run once). For the web URL, use the privacy policy page (its "Keeping and deleting your data" section). The privacy policy tells users to email you. Put the privacy-policy URL (section "Keeping and deleting your data") in the Data safety deletion-request field. Strongly consider adding a real "Delete my account" function (see handoff notes).

## 7. Release
1. Production or Closed testing -> Create release -> upload the `.aab`.
2. Release name `1.0.0`. Let Play manage signing (recommended; Play will re-sign with the App Signing key from step 3).
3. Fill in the Target audience, News app (No), COVID (No), Government app (No), Financial features (none), Health (none) declarations.
4. After the first upload, copy the App signing SHA-256 into assetlinks.json (step 3) and re-check the verification.
5. Send for review (typically a few days for new apps).

## 8. Testing the TWA before release
- `bubblewrap install` on a phone with USB debugging, open the app. No address bar at the top means the asset link is verified. A bar at the top means the fingerprint/package id or file location is wrong.
- Chrome on the phone: `chrome://inspect` -> verify; or `adb shell am start -a android.intent.action.VIEW -d "https://randomuser2737d.github.io/LittleLanes/"`.
- Chrome caches assetlinks for a while; fully close the app and wait a few minutes after changing it.

## 9. Updating later
Only update the website. The TWA loads the live site and the service worker offers new versions. A new `.aab` is only needed to change the icon, package settings, target API level (Play requires a recent one yearly) or the manifest values baked into the app.
