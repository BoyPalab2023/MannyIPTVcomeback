# MannyPlay automatic GitHub Releases updates

MannyPlay checks for updates automatically (the default setting is enabled): once shortly after startup and then every six hours. It verifies the release manifest's ECDSA signature and the downloaded file's SHA-256 before offering an update.

## First updater-enabled build

The repository version is now **2.0.1 (build 2022)**. Devices on an older build need this first updater-enabled APK installed once manually; later versions are detected through GitHub Releases.

## One-time GitHub setup

1. Open the repository's **Settings → Secrets and variables → Actions**.
2. Add a repository secret named `UPDATE_SIGNING_KEY_BASE64`.
3. Set its value to the Base64-encoded contents of the existing private update-signing key file (`~/.vyse/update-signing-key.pem` on the release computer). Do not generate a new key: it must match the public key embedded in `lib/data/updates/update_signature.dart`.
4. Never commit the private key or paste it into an issue, chat, or source file.

The release workflow checks that the private key matches the app's embedded public key. It fails closed if the secret is missing or the key does not match.

## Publishing a release

1. Ensure the Android release keystore and existing `SERVER_CONFIG` Actions secret are configured.
2. Push a version tag matching `pubspec.yaml`, for example `v2.0.1`.
3. GitHub Actions builds the signed Android Phone APKs and Windows installer/portable ZIP. Only when both builds pass does it publish the release to `BoyPalab2023/MannyPlay-Releases` (not the source-code repository).
4. The release includes `latest.json`, `latest.json.sig`, platform installers, and `SHA256SUMS.txt`. Installed apps check `MannyPlay-Releases` first and keep the configured account update addresses as fallback mirrors.

## Important Android behavior

The app automatically checks and presents a verified update prompt. Android still requires the user to confirm installation in the system installer; a normal app cannot silently replace itself. The first build containing the GitHub Release feed check must be installed once manually on devices running an older build. After that bootstrap update, later releases are detected automatically.
