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
