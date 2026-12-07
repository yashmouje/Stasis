# Stasis: guide for coding agents

Stasis is a menu bar battery manager for Apple Silicon MacBooks: charge limits, power metrics and battery longevity features. This repository is a fork of [srimanachanta/Stasis](https://github.com/srimanachanta/Stasis). It targets macOS 14.8+ and Swift 6, with SwiftUI for all UI.

## Layout

| Path | What it is | Runs as |
|---|---|---|
| `Stasis/` | The menu bar app: UI, charge logic (`Services/ChargeManager.swift`), settings | The user |
| `Helper/` | XPC service that **reads** SMC sensors (voltage, current, temperature) | The user |
| `ChargingHelper/` | LaunchDaemon that **writes** SMC keys (charge inhibit, adapter, MagSafe LED), registered with `SMAppService.daemon` | root |
| `SMCPower/`, `SMCTypes/` | Shared frameworks wrapping SMC keys via the `SMCKit` package | n/a |

The app never talks to the SMC directly. Reads go through `Helper`, writes through `ChargingHelper`, both over XPC.

## Building

There is no test target. Verify changes by building, and by running the app when behaviour changes.

```bash
# Compile check, no signing needed
xcodebuild -project stasis.xcodeproj -scheme stasis -configuration Debug CODE_SIGNING_ALLOWED=NO build

# Signed build (required for the root helper and Advanced Controls)
xcodebuild -project stasis.xcodeproj -scheme stasis -configuration Debug \
  DEVELOPMENT_TEAM=<team ID> -allowProvisioningUpdates build

# Release build
xcodebuild -project stasis.xcodeproj -scheme stasis-release -configuration Release \
  DEVELOPMENT_TEAM=<team ID> -allowProvisioningUpdates build
```

- **Never commit a team ID.** The project keeps `DEVELOPMENT_TEAM = ""` so every builder uses their own. Pass the team on the command line as above. Don't write signing identities, emails or other personal details into any tracked file.
- Run a Release build before pushing.

## Security invariants: don't weaken these

- `ChargingHelper/main.swift` accepts XPC connections only from `com.yashmouje.stasis` signed by **the same team as the helper itself**, read at runtime. Unsigned or ad-hoc builds have no team, so the helper refuses to start. That's intended. If Advanced Controls don't work, the fix is a team-signed build, not a looser check.
- The helper resets SMC keys to defaults when its **last** client disconnects, not on every disconnect.
- The app must never download or run code from the network. The update checker (`Services/UpdateChecker.swift`) only opens the GitHub release page.
- The helper validates every value it is sent (e.g. MagSafe LED states against `MagSafeLEDState`). Keep new commands just as narrow.

## Charging paths

- **macOS 27:** the SMC charge-inhibit keys are entitlement-gated, so the charge limit uses the private PowerUI framework (`Services/NativeChargeLimit.swift`). It allows only 80, 85, 90, 95 and 100%. Targets below 80% (desk mode, heat-aware limit) are held by cutting the adapter, which needs the helper. The charge limit itself needs no helper.
- **macOS 14.8–26:** charging is controlled through the SMC keys `CH0C`/`CHTE` (inhibit) and `CH0I`/`CHIE` (adapter) via the helper.
- So far only macOS 27 has been tested. Treat changes to the older SMC path as untested and say so.
- `IOKit` doesn't report battery temperature on macOS 27. It comes from the SMC, polled every 30 seconds.

## Releases

- Set `MARKETING_VERSION` to match the release tag (`v0.4.0` → `0.4.0`). The update checker compares the two, and a mismatch reports an update forever.
- Before publishing, inspect the signing certificate of the built app (`codesign -d --extract-certificates`). Apple Development certificates embed the Apple ID's email address.

## Coding guidelines

- Prioritize correctness and clarity. Speed and efficiency are secondary unless specified.
- Don't write comments that summarize code. Comment only to explain a non-obvious *why*.
- Prefer existing files unless adding a new logical component. Avoid many small files.
- Async operations that can fail must surface errors to the UI so users get meaningful feedback.
- Avoid creative additions unless explicitly requested.
- Use full words for names (no abbreviations like `q` for `queue`).
- Use `SMCKit.shared` for SMC access in the helpers, with string literal keys (e.g. `try SMCKit.shared.read("B0TE")`).
- Avoid force unwrapping (`!`). Use optional binding or propagate errors with `throw`.
- Prefer structured concurrency (`Task`, `async`/`await`) over GCD and completion handlers.
- Make UI-affecting state changes on the `@MainActor`.
