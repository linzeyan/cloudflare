# Simple CF — Privacy Policy

_Last updated: 30 August 2026_

Simple CF ("the app") is an unofficial, third‑party client for managing your
Cloudflare account from iPhone and iPad. It is **not affiliated with or endorsed by
Cloudflare, Inc.**

## Summary

The app collects **no** personal data. It has **no backend server** and **no
analytics or tracking** of any kind.

## Your Cloudflare API token

- To use the app you provide a **Cloudflare API token that you create yourself**.
- The token is stored **only on your device**, in the system **Keychain**.
- The token is sent **only to Cloudflare's API** (`api.cloudflare.com`) over HTTPS,
  to perform the actions you request (viewing and editing DNS records, viewing
  Workers/Pages, and viewing analytics).
- The token is **never** sent to the developer or to any third party.
- You can remove the token at any time from **Settings → Remove token / Sign out**,
  which deletes it from the Keychain.

## Network diagnostics

The **Network** screen makes one additional request, which does not carry your API
token: `www.cloudflare.com/cdn-cgi/trace`, over HTTPS, which reports the public IP
address your device is connecting from — the value the screen displays.

Its DNS look-up, which you start yourself with the **Look up** button, uses your
device's own DNS resolver: whichever server your network, VPN, or DNS profile
provides. Those queries go where your device already sends every other DNS query;
the app introduces no resolver of its own and stores no result.

## Data we collect

**None.** The developer does not collect, store, transmit, or have access to any of
your data. The app contains no third‑party SDKs, advertising, or trackers.

## Data Cloudflare processes

When you use the app, your requests go directly to Cloudflare. Cloudflare's handling
of that data is governed by Cloudflare's own privacy policy:
<https://www.cloudflare.com/privacypolicy/>

## Preferences stored on device

The app stores a few non‑personal preferences on your device (appearance, language,
and the app‑lock toggle). These never leave the device.

## Children

The app is not directed to children and collects no data from anyone.

## Changes

If this policy changes, the updated version will be posted at this page.

## Contact

Questions: zeyanlin@outlook.com
