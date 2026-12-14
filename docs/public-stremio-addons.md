# Public Stremio add-ons in MannyPlay

Settings → Add-ons → Public Stremio add-ons reads the public Stremio catalogues directly. It does not use `accountServer`, a MannyPlay-hosted index, or the legacy scraper-repository index.

## Sources

- **Community:** `https://v3-cinemeta.strem.io/addon_catalog/all/community.json`
- **Official:** `https://raw.githubusercontent.com/Stremio/stremio-official-addons/master/index.json`

The Community list is the live Stremio `addon_catalog` resource. The Official list is Stremio's published official add-on descriptor index.

## Compatibility and installation

MannyPlay currently lists only add-ons with an HTTPS `/manifest.json` transport URL and at least one supported capability: streams, subtitles, metadata/catalogues, or add-on catalogues. Legacy transports, local-network endpoints, adult-marked add-ons, and add-ons that expose only unsupported Stremio resources are omitted.

Install uses the existing `Addons.install` path, so installed add-ons are saved with the user's normal MannyPlay add-on settings. An add-on that declares `configurationRequired` is not silently installed: its configuration page is opened first. After completing provider setup, the user can add the resulting manifest URL through Settings → Add-ons.

The catalogue is third-party content. Users should install only add-ons from providers they trust. A listed add-on may change, become unavailable, or expose functionality that differs from Stremio; the compatibility filter is not a security or quality certification.
