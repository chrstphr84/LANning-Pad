# Setting up local code signing

This is a handoff for whoever, person or coding agent, sets up stable signing for LANning Pad on a Mac. Read all of it before running anything.

## Why this exists

Builds are ad-hoc signed by default. macOS stores privacy permissions (Input Monitoring in particular, which the app's advanced Show Pad shortcuts need) against a code signature. An ad-hoc signature's designated requirement is the build's exact hash:

```
designated => cdhash H"4ed3ada8…"
```

So every new build counts as a new app, and Input Monitoring has to be granted again after each update.

Signing with a certificate changes the designated requirement to "this bundle ID, signed by this certificate". That stays the same from build to build, so a permission granted once carries over to later builds signed the same way.

The repo already has the pieces:

| File | What it does |
|---|---|
| `macos/make-signing-cert.sh` | Creates a self-signed code-signing identity, **"LANning Pad Local Signing"** (RSA 2048, 10 years, EKU codeSigning), and imports it into the login keychain. Does nothing if it already exists. |
| `macos/build-app.sh` | Signs with `$LANPAD_SIGN_IDENTITY` if set, otherwise with "LANning Pad Local Signing" if it's in the keychain, otherwise ad-hoc. If signing with an identity fails, it prints a warning and falls back to ad-hoc. The last line says which was used. |

## What went wrong the first time

On the first Mac it was tried on, the script created the identity fine, but every `codesign` with it failed:

```
errSecInternalComponent
```

That error means macOS wanted to ask the user before letting `codesign` use the new private key, and the shell couldn't show that prompt. The prompt needs the user's **login password**, and the user couldn't enter it on that Mac. The fix was setting the key's partition list (see Troubleshooting). Approving in the dialog never stuck, but after the user ran `security set-key-partition-list` there, `codesign` signed with no dialog, including from an agent's shell. `make-signing-cert.sh` now does this step itself.

## Rules for the agent doing this

- **Never type, ask for, store or script the user's login password.** That includes `security unlock-keychain -p …` and `security set-key-partition-list -k <password>`. The user approves key access themselves in the macOS dialog.
- **Never click or answer macOS permission dialogs** for the user: keychain access, Input Monitoring, firewall, "Quit & Reopen". Say which dialog is waiting and let them answer it.
- Use only the self-signed "LANning Pad Local Signing" identity. Don't use any other certificate in the keychain (for example an employer's Apple Development certificate), even if `security find-identity` lists it.
- Don't run `tccutil reset` or change privacy settings without the user's explicit OK each time.
- Don't quit or restart the user's running copy of LANning Pad without asking.
- Commits: run `git config user.email` first. It must be `christophernoel@gmail.com` (set it repo-local if not). No co-author or "generated with" lines in commit messages.

## Steps

Run these in a normal Terminal window on the Mac, not over SSH, so macOS can show the keychain prompt.

1. **Get the code.**
   ```bash
   git clone https://github.com/chrstphr84/LANning-Pad.git && cd LANning-Pad
   git config user.email christophernoel@gmail.com
   ```
   This needs Xcode 16 or later (`xcode-select -p` should print a path) and Go (`go version`).

2. **Create the identity.** The user runs this in their own terminal, because it asks for their password:
   ```bash
   ./macos/make-signing-cert.sh
   ```
   It imports the identity, then asks for the **login keychain password** in the terminal, so the key's partition list lets `codesign` use it without a dialog. **The user types it**, not the agent. Run without a terminal (by an agent, for example), the script skips that step and prints the `security set-key-partition-list …` command for the user to run.

   Expect `1 identity imported.` and then `Created "LANning Pad Local Signing".` Check it:
   ```bash
   security find-identity -p codesigning | grep "LANning Pad"
   ```
   It shows `(CSSMERR_TP_NOT_TRUSTED)`. That's normal for a self-signed certificate and doesn't stop signing. Don't "fix" it by changing trust settings.

   Quick signing test:
   ```bash
   cp /usr/bin/true /tmp/lp-signtest && codesign --force --sign "LANning Pad Local Signing" /tmp/lp-signtest && echo SIGNED
   ```

3. **Build.**
   ```bash
   ./macos/build-app.sh
   ```
   With the partition list set, there's no dialog, and an agent's shell can build too. If a dialog does appear and keeps returning after the password, see Troubleshooting.

   Success is the last line reading:
   ```
   Built dist/LANning Pad.app (<version>, signed LANning Pad Local Signing)
   ```
   If it says `signed ad-hoc` with a warning above it, see Troubleshooting.

4. **Confirm the signature.**
   ```bash
   codesign -dvv "dist/LANning Pad.app" 2>&1 | grep -E "^(Identifier|Authority)"
   codesign -d -r- "dist/LANning Pad.app"
   ```
   Expect `Identifier=io.github.chrstphr84.lanningpad`, `Authority=LANning Pad Local Signing`, and a designated requirement naming the identifier and a certificate hash, not `cdhash`.

5. **Build again.** Run `./macos/build-app.sh` a second time. It should finish with no dialog and still say `signed LANning Pad Local Signing`.

6. **Install and grant Input Monitoring one last time.**
   ```bash
   make install-app
   ```
   This quits a running LANning Pad, replaces `/Applications/LANning Pad.app`, and reopens it. Ask the user before running it if the app is open. Then the user opens Settings › General and clicks **Allow…** next to the shortcut, or turns on LANning Pad in System Settings › Privacy & Security › Input Monitoring. If an older LANning Pad entry is already in that list, remove it with **−** first.

7. **Prove permissions survive an update.** Bump nothing. Just rebuild (`./macos/build-app.sh`) and reinstall (`make install-app`). The Input Monitoring switch should still be on, and Settings should no longer show **Allow…**. A tap or long-press shortcut should open the pad. That's the whole point: before this, a rebuild lost the permission.

## Troubleshooting

**The keychain prompt keeps coming back after the password is entered.** This happened on the first Mac before the script set the partition list itself, and the partition-list command below fixed it there. Each time the password was accepted, the same dialog opened again, and the build failed with `errSecInternalComponent`. There are two likely causes:
- The key's *partition list* doesn't include Apple's tools. Since macOS 10.12, a key imported with `security import` can need this. Approving in the dialog doesn't fix it, so it asks forever.
- The login keychain's password no longer matches the macOS login password, which is common after a password change on a managed Mac. Then the dialog rejects the password silently and asks again.

Fix the first one. The user runs this in Terminal and types their **login keychain password** at its prompt. `-l` limits it to this one key, so no other signing key in the keychain is touched:
```bash
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -t private -l "LANning Pad Local Signing" ~/Library/Keychains/login.keychain-db
```
If it says the password is wrong when it's the correct login password, it's the second cause. The user fixes it in Keychain Access (**Change Password for Keychain "login"**) or by resetting the login keychain, which is their call. Then they retry the command above.

**`errSecInternalComponent` with no dialog at all.** The shell can't show UI: an SSH session, `tmux` started before login, or an agent's shell. Run step 3 in Terminal.app on the Mac itself, or use the partition-list command above, which needs no dialog.

**The keychain is locked.** `security show-keychain-info ~/Library/Keychains/login.keychain-db` errors. The user unlocks it by logging in, or in Keychain Access. Don't unlock it with a password on the command line.

**Starting over.** Remove the identity, then rerun step 2:
```bash
security delete-identity -c "LANning Pad Local Signing" ~/Library/Keychains/login.keychain-db
```
Builds signed with a new identity count as a different app again, so Input Monitoring needs one more grant.

**Signing ad-hoc on purpose.** `LANPAD_SIGN_IDENTITY=- ./macos/build-app.sh`

## Releases

`make publish-release` uploads whatever `dist/` holds, so a release built on this Mac is signed with this Mac's identity.

That should help: anyone updating from one such release to the next keeps their permissions, on any Mac. Not verified yet, though. On another Mac the certificate isn't trusted, and keeping permissions should depend on the signature matching, not on trust.

The other effects:
- The first build signed this way is a new identity for everyone, so users grant Input Monitoring once more after that update.
- Gatekeeper still treats a downloaded app as from an unidentified developer, the same as ad-hoc.

Before relying on it:
- Do all releases from the Mac that holds the identity. A release built elsewhere is ad-hoc or signed with a different identity, and everyone loses permissions again.
- Export the identity (Keychain Access › right-click › Export, `.p12` with a password) to a safe place. Losing it means a new identity and one more grant for everyone. Never commit the `.p12` to the repo.

The release process is in the project notes: bump `VERSION`, update CHANGELOG/README/MANUAL/ROADMAP, `make test`, `./macos/build-app.sh`, commit, annotated tag `vX.Y.Z`, push main and the tag, then `make publish-release`. Ask the user before publishing.

**Input Monitoring is switched on but the app is still denied.** This happened on the first Mac: an entry left over from an ad-hoc build kept the switch on while the signed app was refused. Ask the running app itself rather than trusting the switch:
```bash
lldb -b -p "$(pgrep -x LANningPad)" -o 'expr (int)CGPreflightListenEventAccess()' -o detach
```
`1` means granted, `0` denied. To clear it, the user removes LANning Pad from the Input Monitoring list with **−**, or approves running `tccutil reset ListenEvent io.github.chrstphr84.lanningpad` (it may report clearing more than one record). Then they add `/Applications/LANning Pad.app` with **+**, turn it on, and reopen the app.

**Confirmed on the first Mac (2026-12-14):** after a fresh grant, a reinstall with a different cdhash, signed with the same identity, stayed granted.

## Using signed builds on another Mac

The signing identity never leaves the Mac that created it. The repo holds only source, so pushing commits carries no signature. Any other Mac that builds from the repo signs ad-hoc.

What does carry over is the signed app. To run a signed build on a Mac without the identity, such as one where key access can't be approved:

1. Build on the Mac with the identity and publish a release (`make publish-release`).
2. On the other Mac, install that release, either with **Check for Updates…** or by downloading `LANning-Pad.zip`.
3. Grant Input Monitoring once for the first signed release. Later releases signed with the same identity should keep it. macOS checks the designated requirement (`identifier "io.github.chrstphr84.lanningpad" and certificate leaf = H"<hash>"`), which compares hashes and doesn't need that Mac to trust the certificate. This is expected to work, but hasn't been tested across Macs yet.

On that other Mac:
- **Don't run `make app` or `make install-app`.** A local build is ad-hoc and replaces the signed copy, so permissions are lost again. Take that Mac's copy only from releases.
- **Expect the first Gatekeeper prompt.** A downloaded zip still opens as "unidentified developer" the first time, the same as ad-hoc. In-app updates aren't marked as downloaded from the internet, so they don't hit this.
- **Importing the identity there doesn't help** if that Mac can't approve key access: signing would fail with the same `errSecInternalComponent`.

### The git email doesn't matter

Code signing doesn't use the git email, the GitHub account or the repo. The identity is a local certificate whose only name is "LANning Pad Local Signing", with no email in it. `codesign` asks the keychain for that certificate's private key, and the keychain asks the logged-in macOS user to approve. The first failure was that approval step, not an account mismatch.

## Done means

- `security find-identity -p codesigning` lists "LANning Pad Local Signing".
- Two builds in a row say `signed LANning Pad Local Signing`, and the second shows no dialog.
- After a rebuild and reinstall, Input Monitoring is still granted and the advanced shortcut works with no new **Allow…**.
