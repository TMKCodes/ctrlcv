# Make a release

GitHub builds the files when a version tag appears, and puts them in the release of
that tag: Android APKs for `arm64-v8a`, `armeabi-v7a` and `x86_64`, and a zip for
Windows `x64`. There are two ways:

- **Make the release on GitHub.** It keeps your title and text, and gets the files and
  the instructions for installing them. It is public at once, and has no files until
  the build is done.
- **Push only the tag.** GitHub then makes a draft that only maintainers can see, so
  you can try the files before publishing it.

## Once: make the signing key

Android installs an update only if it is signed with the same key as before.

- **If you lose the key, nobody can update.** Everyone has to remove ctrlcv and pair
  again.
- **Whoever gets the key can make fake updates** that phones accept.

Make the key on your own computer, outside the project folder. `keytool` comes with
Java. It asks for a new password. Use a long one from a password manager.

    keytool -genkeypair -keystore ctrlcv-release.jks -storetype PKCS12 -alias ctrlcv -keyalg RSA -keysize 4096 -validity 20000 -dname "CN=ctrlcv"

Keep a copy of the file and the password in two safe places. Then give both to
GitHub, which stores them encrypted. In PowerShell, in the folder with the key, and
with your own repository instead of `OWNER/ctrlcv`:

    [Convert]::ToBase64String([IO.File]::ReadAllBytes("$PWD\ctrlcv-release.jks")) | gh secret set CTRLCV_KEYSTORE --repo OWNER/ctrlcv
    gh secret set CTRLCV_KEYSTORE_PASSWORD --repo OWNER/ctrlcv

The second command asks for the password. Anyone who can push to the repository can
use these secrets in a workflow, so be careful about whom you let in.

Phones that have a version signed with another key, such as one built on your own
computer, cannot update to a release. Remove ctrlcv from them first, then pair again.

## Each time

1. In `pubspec.yaml`, raise both parts of the version, for example from `0.1.0+1`
   to `0.1.1+2`. Android refuses an update unless the number after `+` has grown.
2. Commit and push to `main`.
3. Tag it with the same version and push the tag:

       git tag v0.1.1
       git push origin v0.1.1

4. Wait for **Release** to finish on the repository's Actions page.
5. Open the draft on the Releases page, try the files, write what changed at the top
   of the text and publish it.

If the build fails, no files were added. Fix it on `main` and move the tag with
`git tag -f v0.1.1` and `git push -f origin v0.1.1`. Never move the tag of a release
that people can already download. Make a new version instead.

## Try it without releasing

On the Actions page, open **Release** and press **Run workflow**. The files appear at
the bottom of the finished run. Without the signing key, the app is signed with a
temporary one and is good only for testing.

## Update the tools

`.github/workflows/release.yml` names an exact version and commit of Flutter and of
each GitHub action. Change both together.
