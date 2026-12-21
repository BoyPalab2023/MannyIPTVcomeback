# Deploy MannyPlay Firestore rules

The Firestore database has been created in Firebase Console. These repository rules must still be deployed; committing the file does not publish rules to Firebase.

From the repository root, with Firebase CLI installed and signed in to the Google account that owns the project, run:

```powershell
firebase deploy --only firestore:rules --project mannyplay-89c6f
```

Then open Firebase Console > Firestore Database > Rules and confirm the deployed rules match `firestore.rules`.

Do not use the Firestore test mode rules for MannyPlay user data. The rules in this repository require Firebase Authentication and restrict each user's documents to their own UID.

## Authentication prerequisite

Before testing Google sign-in, enable Google under Firebase Console > Authentication > Sign-in method. The OAuth provider is not confirmed enabled yet.

## App identifiers

- Android Phone: `com.mannyplay.app`
- Android TV: `com.mannyplay.app.tv`
- Firebase project: `mannyplay-89c6f`

Register the SHA-1 and SHA-256 fingerprints for both Android application IDs in Firebase Project settings > Your apps. Include the fingerprints used by debug and release signing where applicable. Do not put OAuth client secrets or service-account private keys in the app or repository.
