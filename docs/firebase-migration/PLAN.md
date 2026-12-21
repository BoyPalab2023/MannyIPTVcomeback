# MannyPlay Firebase account migration

Branch: `mannyplay-firebase-google-auth-migration`

## Firebase project and registered Android apps

- Project ID: `mannyplay-89c6f`
- Android Phone: `com.mannyplay.app`
- Android TV: `com.mannyplay.app.tv`
- Windows OAuth: Desktop OAuth client supplied by the project owner.
- Google sign-in must be enabled in Firebase Authentication before sign-in tests.

## Target architecture

- Firebase Authentication is the shared identity provider on Phone, TV, and Windows.
- Android uses the native Google sign-in flow and exchanges the Google credential with Firebase Auth.
- Windows uses the supplied Desktop OAuth client with PKCE, then exchanges the Google identity token with Firebase Auth.
- Firestore stores per-user sync items under `users/{uid}/items/{itemId}`.
- Guests continue using local storage; signing in enables cloud sync.
- PocketBase remains in place until all sync categories have been migrated and verified.

## Firestore data model

Each sync item is stored at:

`users/{firebaseUid}/items/{stableItemId}`

Fields:
- `kind`: sync category (for example `progress`, `mylist`, `settings`)
- `key`: item key within the category
- `data`: item payload map
- `updated_ms`: last-change timestamp in milliseconds
- `deleted`: tombstone flag, preserving deletion across devices

The Firestore rules in `firestore.rules` require authentication and restrict every read/write to the matching Firebase UID.

## Migration safety

1. Add and test Firebase authentication without changing the existing PocketBase sync path.
2. Implement a Firestore adapter matching the existing sync semantics, including merge behavior, tombstones, retries, and multi-device updates.
3. Verify Phone, TV, and Windows using the same Google account.
4. Migrate existing data or provide an explicit first-sync merge; never silently overwrite local data.
5. Remove PocketBase account code only after parity and recovery tests pass.

## Required Firebase Console setup

1. Enable Google in Authentication > Sign-in method.
2. Create the Firestore database in production mode.
3. Deploy `firestore.rules` before enabling client sync.
4. Confirm the Android Phone and TV apps remain registered in this project.
5. Keep OAuth client secrets and service-account private keys out of the repository and client apps.


## Implementation constraints found during code inspection

The current app's `Account` and `AccountSync` are PocketBase-backed. In particular, `AccountSync` currently reads and writes a PocketBase `user_items` collection, subscribes to PocketBase realtime events, and stores its local merge fingerprints in SharedPreferences. The Firestore path above is therefore a new adapter target, not a drop-in replacement for the existing collection.

### Firestore adapter contract

- Preserve the existing `SyncSource` interface and its per-kind opt-in settings.
- Use the Firebase Auth UID as the only owner identifier; do not accept a user ID supplied by a client payload.
- Use deterministic document IDs derived from both `kind` and `key` (for example, a SHA-256 digest of the UTF-8 string `kind/key`) so retries update the same item instead of creating duplicates.
- Store the existing payload unchanged in `data`; retain `updated_ms` and `deleted` tombstones.
- Encode and decode Firestore REST typed values explicitly. Do not serialize Dart maps directly as Firestore REST documents.
- Page collection reads; do not assume one response contains every item.
- Chunk writes within Firestore commit limits and preserve per-item retry/error handling.
- Since a REST-only adapter has no Firestore realtime listener, poll while the app is active and reconcile using the existing `_Known` hashes/timestamps. Resume a reconciliation when the app returns to foreground.
- Keep the old PocketBase implementation available behind a migration boundary until parity tests pass. Do not delete PocketBase data or credentials as part of the first rollout.

### Authentication contract

- Android Phone and Android TV use the native Google Sign-In SDK with their registered package/SHA fingerprints.
- Windows uses the registered Desktop OAuth client and the installed-app authorization-code flow with PKCE. Never embed a client secret or service-account key.
- Exchange the Google credential with Firebase Authentication using the project's Web API key, then use the resulting Firebase ID token for Firestore requests.
- Persist only the Firebase refresh token in platform-secure storage; keep short-lived ID tokens in memory and refresh them as needed.
- Guest mode must not create a Firebase account or upload local data.
- Account UI must provide Google sign-in and sign-out; do not offer email/password registration or password-reset flows for the new Firebase identity.

### Rollout gates

1. Implement and unit-test the Firebase Auth token lifecycle on each target platform.
2. Implement and unit-test Firestore REST serialization, pagination, deterministic IDs, batching, and error handling.
3. Wire the new adapter behind an explicit migration switch while PocketBase remains available for recovery.
4. Test first sign-in with both empty and populated local data; verify merge direction and tombstones.
5. Test the same account on Phone, TV, and Windows, including offline edits and subsequent reconciliation.
6. Only after all gates pass, remove the PocketBase account/sync dependency and obsolete UI.


## Implementation progress

### First implementation slice (not yet wired into the account UI)

- Added `google_sign_in: ^7.2.0` for Android Phone and TV native Google identity.
- Added `FirebaseAuthService`:
  - Exchanges Google ID tokens through Firebase Identity Toolkit.
  - Saves only the Firebase refresh token using `flutter_secure_storage`.
  - Restores sessions through the Firebase Secure Token endpoint.
  - Keeps the short-lived Firebase ID token in memory for later Firestore requests.
- Added initial Firestore adapter tests for deterministic IDs, multi-page reads, typed-value decoding/encoding, and 400-document commit chunking. These tests are committed but have not been run yet.
- Added `FirestoreSyncStore`:
  - Reads all user item documents with page-token pagination.
  - Uses deterministic SHA-256 document IDs and Firestore REST typed-value encoding/decoding.
  - Writes full item documents in chunks of 400, below Firestore's 500-write commit limit.
- Added `WindowsGoogleOAuth`:
  - Uses the registered Windows Desktop OAuth client.
  - Opens the system browser and listens on a loopback redirect.
  - Validates OAuth state and uses PKCE (S256).
  - Exchanges the authorization code without embedding a client secret, then hands the Google ID token to Firebase Auth.

### Remaining before this is user-facing

- Wire the platform sign-in flows into the existing account sheet and account state.
- Replace the PocketBase-backed account session carefully without breaking existing sync.
- Verify the Firestore REST adapter connection to `AccountSync` on real Phone, TV, and Windows devices, including merge/tombstone behavior and foreground polling.
- Expand automated coverage for auth token lifecycle and integration behavior, then run the Firestore adapter tests plus Android Phone, Android TV, and Windows builds.
- Do not remove PocketBase or enable cloud sync until those checks pass.

The new services are an initial implementation slice only. They have not yet been compiled or device-tested in this environment.

### Firestore adapter test coverage added

- Added `test/firestore_sync_store_test.dart` covering deterministic IDs, multi-page reads, nested typed-value decoding, 400-write chunking, and permission-error propagation.
- The tests are committed but have not yet been executed in a Flutter environment.
- The account sheet and the production `AccountSync` path are still PocketBase-backed. Firebase sign-in is not yet exposed to users, and Firestore sync is not yet active.

### Google sign-in integration checkpoint

- Added Firebase Authentication session restore and Google ID-token exchange to `Account`.
- Added the Google sign-in action to the account sheet.
- Android uses the native Google Sign-In SDK; Windows uses the desktop OAuth loopback + PKCE flow.
- Firebase refresh tokens are stored using Flutter Secure Storage; Firebase ID tokens remain in memory.
- Firebase accounts use the Firestore REST adapter from the existing `AccountSync` engine. The same per-kind opt-in, local-first merge, timestamps, tombstones, and `_Known` fingerprints are retained. Firestore REST has no realtime listener, so other-device changes are reconciled by a 30-second polling loop while the app is active. A transient failure leaves polling enabled for recovery.
- Legacy PocketBase sign-in and registration remain visible temporarily for backwards compatibility. Do not remove PocketBase until Firebase sync parity and migration tests pass.
- Added a dedicated GitHub Actions workflow for `test/firestore_sync_store_test.dart`. The initial adapter-only run passed. A new run is validating the Firestore sync connection changes; Android/TV/Windows builds and live-device sync tests remain outstanding.
