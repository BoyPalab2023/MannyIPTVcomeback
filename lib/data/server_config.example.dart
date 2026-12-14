// Where this build's own servers are.
//
// Copy this file to `server_config.dart`, next to it (git ignores that name), and fill it in.
// The build needs the copy to exist, even if you leave both values as they are here.
//
// MannyPlay builds use only a backend that the project owner controls. The Cloudflare Worker API is not yet a PocketBase-compatible replacement; do not point accountServer at it until the Flutter client migration is complete.
// repository.

/// Legacy PocketBase-compatible account server. Keep empty until the MannyPlay API adapter is integrated.
/// Do not set this to the new Worker URL yet. Left empty, account features remain disabled; everything else
/// works.
const accountServer = '';

/// Where your signed `latest.json` is published, asked in order (see scripts/make_update.py).
/// Left empty, the app never looks for an update.
const updateListAddresses = <String>[];
