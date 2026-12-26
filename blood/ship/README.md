# Share links with Inkling Blood

For the separate, reversible Mac upgrade, see [Try Blood in place of Inkling](TRIAL.md).
For the simulator rehearsal and backup checks, see [Plan an iPhone upgrade and return](iphone/README.md).

The default iPhone download uses a wildcard profile. It cannot share a queue with an extension.
CI also builds `blood-phone-share`, which requires two explicit development profiles.
Both downloads use the same **Inkling Blood** library, separate from Inkling.

## Enable Share on the Mac that serves the download

1. In [Apple Developer](https://developer.apple.com/account/resources/identifiers/list), select team `Q6NAWA42Y2`.
2. Under **Identifiers**, register App Group `group.com.tobygodat.inkling.blood`.
3. Create or edit both explicit App IDs:
   - `com.tobygodat.inkling.blood`
   - `com.tobygodat.inkling.blood.share`
4. For each ID, enable **App Groups**, select **Configure**, assign the group from step 2, and save.
5. Under **Profiles**, generate an **iOS App Development** profile for each ID.
   Select the same registered iPhone and Apple Development certificate in both.
   The certificate's private key must already be on the signing Mac.
6. Save the profiles outside the checkout, at these exact paths:
   - `~/.local/share/inkling-blood/profiles/com.tobygodat.inkling.blood.mobileprovision`
   - `~/.local/share/inkling-blood/profiles/com.tobygodat.inkling.blood.share.mobileprovision`
7. After `blood-main` publishes both artifacts, run `blood/ship/install.sh --share` from the repo root.
   This replaces the local updater and starts automatic updates for both the Mac and the iPhone page.
8. Check `~/.local/share/inkling-blood/update.log` for the checked Share IPA before you install it on the phone.

If signing fails, the previous download stays available. To switch back to the wildcard download,
run `blood/ship/install.sh` without arguments. To stop updates and take down the page, run `blood/ship/install.sh --off`.

## Build an IPA on Linux

Place the two profiles with the same filenames beside `key.pem` and `cert.der` in your private development directory.
Run `blood/sideload.sh --share /absolute/path/to/directory`. To build without Share, omit `--share`.
Both commands write `blood/out/device/InklingBlood.ipa` after validation.

## Verify Share without a phone

On a Mac with Xcode, XcodeGen, and Blood, run `blood/app/snap.sh iphone FoundationJourney/testSafariShare`.
The test uses a new simulator, an isolated QA App Group, and a loopback article server.

To inspect a signed IPA, run `python3 blood/ship/phone.py ipa share /path/to/InklingBlood.ipa`.
Use `zip` instead of `ipa` for the unsigned `blood-phone-share.zip` from CI.
Archive checks do not prove that iOS accepts the profiles or grants access on a registered phone.
