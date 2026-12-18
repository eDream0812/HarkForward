# AGENTS.md

HarmonyOS (ArkTS/ArkUI, stage model) app that subscribes to system notifications and forwards them to chat/webhook push channels. One module: `entry`. Minimum device API is 23 (HarmonyOS 6.1); compile/target SDK is 26.

## Commands

There is no checked-in `hvigorw` wrapper. Use the DevEco Studio/CLT one (on macOS: `/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin/hvigorw`).

- Install deps after changing `oh-package.json5`/lockfile: `ohpm install --all` (OHPM, not npm). There are no runtime npm deps; use system `@kit.*` modules.
- Build: `hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon`
- Release-style build: same with `-p buildMode=release`; output is `entry/build/default/outputs/default/`.
- Lint: run CodeLinter from DevEco Studio using `code-linter.json5`. Security rules are configured as errors; there is no npm lint script.
- Tests: `entry/src/test` is a Hypium local-unit template; `entry/src/ohosTest` is the on-device `ohosTest` target. No CI/test task is wired up. A successful HAP build does not validate notification forwarding; that requires a real device with Bluetooth pairing, notification-subscription ACL, and system notifications.

## Where Things Live

- `entryability/EntryAbility.ets` starts the UI and self-heals notification subscription/keep-alive on launch/foreground.
- `extensionability/NotificationSubscriberExtAbility.ets` is the forwarding core: receive, filter, write history, enqueue, send.
- `extensionability/CallKeepAliveWork.ets` is the workScheduler target for hourly keep-alive and one-shot offline retries.
- `pages/IndexPage.ets` is the only page (no router); tabs are in `tabs/`.
- `PreferencesUtil` owns the `bark_forwarder_prefs` store. `ServerStore` is a UI-only singleton; the extension always reloads config/servers from Preferences.
- `BarkSender.send` dispatches to channel senders; HTTP requests go through `HttpUtil` (senders import `http` only for `RequestMethod`).

## Notification Path Invariants

- `onReceiveMessage` must `await processNotification`. Fire-and-forget lets the extension process die before the send completes.
- Sending is write-ahead: enqueue in `OfflineQueueManager` and mark inflight before HTTP, then `settle()` after results. Keep `flush()` after the current notification, not before it.
- Send to all eligible servers in parallel; serial sends exceed the short extension lifetime.
- Do not remove the RunningLock, suspend-delay request, or keep-alive self-heal without understanding HarmonyOS background process reclamation.
- The extension process must not write `app_config` (it may write only the learned-name map). The main process consolidates learned names.
- Keep the notification path quick. Long blocking work belongs outside `processNotification`.

## Persistence Rules

- `PreferencesUtil.persistenceLock` is non-reentrant. Public `save*` methods acquire it; `saveNotificationHistory` and `saveOfflineQueueDirect` are lock-free only for callers already holding it. Never call a locking method inside the lock.
- UI and extension have separate static state. Re-read from disk before mutating shared persisted lists (see `OfflineQueueManager.reloadFromDisk`).
- Persisted models use hand-written serialization (`AppConfig`, `PushServer`, `NotificationRecord`, `OfflineQueueItem`). Add new fields in both to/from directions. Defaults belong in field initializers; `fromJson` uses `??` against a new instance.
- `PushServer.encryptionKey` is intentionally memory-only: it is omitted from `toJson` and must be copied explicitly in `clone()`. Other new memory-only fields need the same treatment.

## Channels

- `utils/ServerTypes.ets` is the single source for type strings. Use `isBarkType()` / `server.isBark()` for new code instead of raw string comparisons.
- Adding a channel touches: `ServerType` + append `SERVER_TYPES` (do not reorder existing entries), a new `isXType`/predicate, display name/subtitle/badge, `PushServer` fields + `isValid()`, `ServerDraft.fromServer`/`toServer`, the `ServerSheet` form, a sender, and a dispatch branch in `BarkSender.send`.
- Keep `isUsable()` as `enabled && isValid()`; do not duplicate that condition.
- HTTP 2xx is not automatically success: some channels return 200 with a business error code. Preserve the business-code checks and the retry classification in `BarkSender.withRetry` (DNS/connection vs business errors).

## UI

- This repo uses ArkUI state management V2: `@ComponentV2`, `@Local`, `@Param`, `@Event`, `@ObservedV2`, `@Trace`. Do not mix in V1 `@State`/`@Observed`.
- Compile/target is API 26 but the app runs on API 23. API 26 immersive-material capabilities are guarded in `MaterialConfig` with `deviceInfo.distributionOSApiVersion` and `@Available`; always keep a solid-color fallback.
- Use theme resources (`$r('app.color...')`) and shared constants/status classes (`AppConstants`, `RecordStatus`, `FilterMode`, `ThemeMode`) instead of duplicating literals.

## Logging and Secrets

- Use `Logger`, never raw `hilog`: it includes file logging and redacts titles, bodies, tokens, URLs, usernames, and Bluetooth MACs. Do not add logging paths that bypass `Logger.sanitize`.
- Secrets belong in `AssetKeyStore` (Asset Store Kit), not Preferences JSON. Keep `encryptionKey` out of `PushServer.toJson`.
- Bundle name `com.harmonysendios.bark` is duplicated in `AppConstants`, `AppScope/app.json5`, and the release workflow; update all three if it changes.

## Versioning and Release

- Git tags are the version source. `AppScope/app.json5` versions are placeholders for local builds; do not bump them by hand for a release.
- Use `bin/release --dry-run` first, then `bin/release --bump major|minor|patch|current --stage beta|stable` (add `-y` only for automation). The script requires a clean worktree, switches to `main`, and creates/pushes only a tag; `main` is protected.
- Version rule lives in `bin/versioning.sh`: tag `vX.Y.Z[-beta.N]`, in-package `versionName` is `X.Y.Z[.N]`, `versionCode = (X*1000000 + Y*1000 + Z)*100 + slot` (beta N, stable 99). Legacy `Ver*` tags are accepted as baselines.
- A tag push runs `.github/workflows/release.yml`, which injects the version and strips signing to produce an unsigned HAP. The artifact cannot be installed as-is and must be signed separately.
- The repo uses sha256 git object format; the workflow installs a newer git before checkout. Leave that step in place.

## Style

- UI copy and most comments are Chinese. Preserve the existing “why” comments: they document hard-won behavior around process lifetime, persistence races, and channel quirks. Match the surrounding 2-space, semicolon, explicit-type style.
