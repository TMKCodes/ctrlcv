## For the phone, Android 10 and newer

| File | For |
| --- | --- |
| `ctrlcv-{version}-android-arm64-v8a.apk` | Almost all phones. Try this one first |
| `ctrlcv-{version}-android-armeabi-v7a.apk` | Old or very cheap phones, if the first one does not install |
| `ctrlcv-{version}-android-x86_64.apk` | Emulators and some Chromebooks |

Open the file on the phone. Android asks you to allow installing apps from this source.

## For the computer, Windows 10 and 11

Unpack all of `ctrlcv-{version}-windows-x64.zip`, keep the folder together and open `ctrlcv.exe`. If Windows says it protected your PC, choose **More info**, then **Run anyway**. The warning appears because the file is not signed with a paid certificate.

## Check a download

`SHA256SUMS.txt` lists the checksums. With the [GitHub CLI](https://cli.github.com) you can also check that GitHub built a file from this source code:

    gh attestation verify <file> --repo {repo}
