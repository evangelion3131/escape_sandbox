# escape_sandbox

**A sandbox escape proof-of-concept for iOS 26 and 27. Browse the filesystem you were never allowed to touch.**

`escape_sandbox` asks `containermanager` for a sandbox extension token for a path outside its own container, then consumes it. After that the process reads — and, with the right flags, writes — another app's container or a shared App Group as if it were its own.

> Research / educational PoC. Run it only on devices you own.

---

## What it does

- **Container browsing.** Walk any reachable container (App Group, app data, extensions) with real, readable names instead of bare UUIDs.
- **Name resolution.** Reads the container identity from the `com.apple.containermanager.identifier` / `.identity` attributes and a `containermanager` enumeration — no guessing, no metadata-plist permission games.
- **File ops.** Open, read, copy, move, delete, share.
- **Media.** One recursive scan builds a persistent on-disk index. A 5-column grid previews every image and video found, with tap-to-view and video playback.
- **Fast.** The media index survives relaunch — scan once, browse forever.

## How it works, in one breath

1. Point the app at a target path.
2. It swaps its own App Group `Library/Caches` for a symlink to that path.
3. `containermanager` issues a read-write extension token for the swapped path.
4. The token is consumed and the target is yours. The swap is reverted afterwards.

The interesting part is the query, not the payload — no code execution, no signature bypass. It only widens file access for an already-running process.

## Requirements

- **iOS 26.0 – 27.3 beta 1** (Apple closed the hole in 27.3 beta 2).
- **A real device.** The `containermanager` query API does not exist in the simulator.
- A sideload with an **App Group** entitlement (SideStore / AltStore), or a developer build on a paid team.
- On a free Apple ID: enable **App Groups** for the app in your signer. Apple appends your Team ID to the group name; the app resolves it at runtime.

## Build

```bash
# Open the Xcode project in this repository, then:
# 1. Signing & Capabilities → select your Team
# 2. Add capability: App Groups (one group is enough)
# 3. Build to a real iOS device
```

Or sideload the signed `.ipa` from the **Releases** page.

## Usage

1. Set **Target Path** (default: the shared App Group root).
2. Tap **Consume Sandbox Extension**.
3. **Browse Files** — names, not UUIDs.
4. **Media → Preview All Media** — recursive scan, then a 5-across grid.

## Project layout

- Xcode project + app target (SwiftUI shell).
- Objective-C engine that talks to `libsystem_containermanager` and `sandbox_extension_consume`.
- Persistent media index in `Application Support`.

## License

GPL-3.0. See [LICENSE](LICENSE).
