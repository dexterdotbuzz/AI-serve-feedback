# ServeScope release

The active app is `com.zenora.servescope`, App Store ID `6841776563`. Version 1.2.0 (build 4) is live, and `project.yml` holds 1.2.1 (build 5). App Store Connect takes no new version while another one waits for its review, and refuses a build number it has seen, so raise `CURRENT_PROJECT_VERSION` for every upload. Signing uses Zenora INC., Team `6U648B342T`, and the `ServeScope App Store` distribution profile. Keep API keys, private keys, profiles, archives and IPA files outside source control. `Configuration/ExportOptions.plist` contains only non-secret signing identifiers.

## Required gates

1. `swift test`, iOS storage/UI tests and generated-project consistency must pass on the PR head; reciprocal review must pass on the latest head/base before merge.
2. On a **physical iPhone/iPad**, import a full-body side-view clip, select its actual racket hand, inspect all four evidence images, seek/play at 0.25×, compare the skeleton with the actual person, and confirm a no-serve clip does not generate invented observations. Also test rear view, a left-handed clip, cancellation, camera permission denial, local recording and delete/relaunch. After a recording was taken again, used or given up, nothing of the camera may be left in the app's `tmp` folder, and swiping down in the middle of a recording may not close the camera, but there has to be a way out, upright and on its side. No simulator can record a video, so only a device proves that. Synthetic fixtures and macOS tests do not satisfy this gate.
   For auto-cut, on the same device: pick a real recording from Photos, cut it, and confirm that the report used the picture (no 只用聲音判斷 notice), that both versions play, that a removed rally leaves both and can be put back, and that both files are in Photos with picture and sound. The time left has to be about right from its first appearance, and again when the app comes back after a few minutes away during a cut. The simulator has no pose model, so it can only prove the sound-only path.
3. Do not claim benchmark accuracy without a labelled evaluation set. Do not upload an App Store release until the physical-device gate has a receipt.

## Archive and export

```sh
xcodegen generate
xcodebuild -project ActionAndVision.xcodeproj -scheme ActionAndVision \
  -configuration Release -destination 'generic/platform=iOS' \
  -archivePath /tmp/ServeScope.xcarchive \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY='Apple Distribution' \
  PROVISIONING_PROFILE_SPECIFIER='ServeScope App Store' archive
xcodebuild -exportArchive -archivePath /tmp/ServeScope.xcarchive \
  -exportPath /tmp/ServeScope-export \
  -exportOptionsPlist Configuration/ExportOptions.plist
```

The private key of the `Apple Distribution` certificate is not on every Mac. Where `security find-identity -v -p codesigning` lists `iPhone Distribution: Zenora INC.` instead, archive with `CODE_SIGN_IDENTITY='iPhone Distribution'` and the profile `ServeScope App Store iPhone Distribution`, and export with a local copy of `ExportOptions.plist` that names the same two.

Inspect the final `.app`/IPA with REA resource inspection and `asc ipa-info`: bundle/version, minimum OS, permissions, privacy manifest, opaque 1024px icon, retained notices and absence of Debug fixtures. Record archive/IPA SHA-256 with the source revision. Any later product change needs a new archive.

The app UI supports Traditional Chinese (`zh-Hant`); English store metadata does not mean an English UI. Verify that the compiled bundle's development region and declared localizations are `zh-Hant`. Keep `project.yml`'s development language and `CFBundleLocalizations` consistent; the original default `en` incorrectly described the manual Chinese interface.

## App Store Connect

The public API key can register the Bundle ID, provisioning profile and upload an IPA for an existing app. **Creating the new app record and publishing App Privacy answers require an authenticated Apple web session.** A browser login may be used through its UI; never extract cookies or paste passwords/2FA into agent chat. Without that session, preserve the signed IPA and stop at this blocker.

```sh
# Only once, for a new app record; ServeScope already has one.
asc web apps create --name 'ServeScope 網球發球教練' \
  --bundle-id com.zenora.servescope --sku SERVESCOPE-IOS-001 \
  --primary-locale zh-Hant --platform IOS --version 1.0.0
asc metadata validate --dir AppStore/metadata
asc publish appstore --app APP_ID --ipa /tmp/ServeScope-export/ServeScope.ipa \
  --version 1.2.1 --metadata-dir AppStore/metadata --wait --dry-run
```

Set app-info metadata from `AppStore/metadata/app-info`, category Sports, a free price, territories and age rating using actual content (no ads, public user content, messaging, gambling, violence or medical treatment). Set App Privacy to **Data Not Collected** and publish the answers in the Apple UI. This is not implied by merely bundling `PrivacyInfo.xcprivacy`.

Publish `docs/` as GitHub Pages from `main` and verify the privacy/support URLs return 200 before using the metadata. Capture actual **Release** auto-cut, serve analysis and privacy screens at Apple's iPhone/iPad sizes. Do not use Debug/synthetic reports or fabricate evidence for marketing screenshots. Upload them to the app record. Fill review contact with real developer contact data, no invented phone numbers. Review notes must explain that no login is needed, how to cut a video from Photos and how to import a serve clip, plus limits of estimated contact and 2D measurement.

After the physical-device receipt and all metadata are complete, run `asc validate --app APP_ID --version 1.2.1`. Resolve blockers, then execute the publish command without `--dry-run` and with `--submit --confirm`. Check processing and submission readback. Report **submitted**, **in review**, or **available** as observed; an archive, upload or queued submission is not App Store availability.
