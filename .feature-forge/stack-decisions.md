# Stack decisions — Pulse

This is the project-level override for feature-forge. It covers two stacks, scoped by path.

| Scope | Stack | Guidance |
|---|---|---|
| Repository default (everything except `apps/ios/`) | TypeScript on Bun | Use the plugin's `references/stacks/typescript.md` unchanged. Commands are `forge.config.json` `typeCheckCommand` / `testCommand` / `smokeCommand`. |
| `apps/ios/` (`forge.config.json` workspace `ios`) | Swift | The **Swift profile** below. Commands are `workspaces[ios]`. |

A feature uses the Swift profile when its work lives under `apps/ios/`. The `ios-*` epic members are the current examples. A feature that spans both scopes uses each profile for its own part, and verifies each part with that part's commands.

---

## Swift profile (`apps/ios/`)

This profile is written in the shape of a feature-forge `references/stacks/*.md` profile, so it can be upstreamed.

### Discovery protocol

| File | Meaning |
|---|---|
| `Package.swift` | Swift package (SwiftPM). Targets and products are the module boundaries. |
| `*.xcodeproj` / `*.xcworkspace` | Xcode app project. Shared schemes and test plans live under `xcshareddata/`. |
| `*.xcconfig` | Build settings. Builder-specific values go in a gitignored `Local.xcconfig`. |
| `*.xctestplan` | Test plan, which selects test targets and configurations. |

The toolchain is Xcode (`xcodebuild -version`) and Swift (`swift --version`). There are no third-party package managers.

### Project conventions (Pulse)

- The app has no third-party dependencies. It uses Apple SDKs only.
- Code lives in local Swift packages under `apps/ios/Packages/`, and the app target is thin.
  - `PulseKit` is Foundation-only. It must build on macOS for `swift test`.
  - UI modules are targets in `PulseApp`.
- Swift 6 language mode with strict concurrency. UI-observable state is `@MainActor @Observable`, I/O is in `actor`s, and logic that must be tested deterministically is a pure value type with an injected `Clock`.
- Typed throws (`throws(PulseError)`) on the public client API. Callers branch on error cases, never on messages.
- Logging uses `os.Logger`. Addresses are `privacy: .private`, and secrets never reach a logger.
- All user-facing strings are in `Localizable.xcstrings`. Colours come from asset colour sets, never from literals.
- Public-safe placeholders only (CONTRIBUTING.md). Scripts pass relative `-derivedDataPath` / `-resultBundlePath` under `apps/ios/.build/`, so no home paths leak into the repo.

### Archetype adaptations

**00-core-definitions.md**
- Data structures are complete Swift declarations: `struct`, `enum`, `actor` and `final class`, with access control, `Sendable`, `Codable`, `Hashable`/`Equatable` conformances and `///` doc comments on every type and member.
- Errors are a single `Error`-conforming `enum` per module boundary, with associated values. Show the classification table from underlying errors (for example `URLError`) to cases.
- Constants are a caseless `enum` namespace (for example `enum Timing`) using `Duration`.
- Public contracts are protocols and the public method signatures with their `async`, `throws(…)` and isolation (`@MainActor`, `nonisolated`).
- Open wire enums use an `OpenEnum<Known>` wrapper with a documented fallback, never a closed `enum` that fails decoding.

**01-architecture-layout.md**
- Give the full directory tree, including `Package.swift` targets and products, the app target, test targets and test plans.
- Show the module dependency graph and the import rules for each target, such as "PulseKit imports no SwiftUI".
- List build settings by xcconfig file. Signing values are xcconfig variables, never literals in `project.pbxproj`.

**NN-testing-strategy.md**
- Unit and integration tests use **Swift Testing** (`@Test`, `#expect`, parameterised `@Test(arguments:)`). UI tests use **XCUITest**, with `performAccessibilityAudit()`.
- Name the test plan each target belongs to (`Verify`, `ReleaseGuards`, `Screenshots`).
- Stub HTTP with a `URLProtocol` subclass, and use the loopback `PulseMock` for real-transport tests.
- Fixture tests iterate `contract/index.json`. They never hard-code file lists.

### Spec conventions

- Complete Swift signatures, not pseudocode, including isolation and typed throws.
- Every public type and member has a `///` doc comment.
- State the concurrency domain of every stateful type.
- Cross-reference other spec docs by filename.

### Verification adaptations

| Generic check | Swift equivalent |
|---|---|
| "Valid syntax in the project's language" | `apps/ios/scripts/verify --build-only` exits 0 (Swift 6, zero errors) |
| "Module exports follow project conventions" | `public` API matches 00-core-definitions; nothing outside a module depends on `internal` symbols (no `@testable import` outside that module's own tests) |
| "`{typeCheckCommand}` passes" | `workspaces[ios].typeCheckCommand`: `apps/ios/scripts/verify --build-only` |
| "`{testCommand}` passes" | `workspaces[ios].testCommand`: `apps/ios/scripts/verify` (alias `bun run verify:ios`). Never `--quick` in acceptance criteria |
| "Doc comments on every field" | `///` on every public declaration |
| "Build config follows conventions" | Settings in xcconfig; `#include? "Local.xcconfig"`; no `DEVELOPMENT_TEAM` literal in `project.pbxproj` |

### Loop runner (rauf) note

rauf's verify command is project-wide: `profile.verify` in the gitignored `.rauf.json`. When running an `ios-*` backlog, set it to `bun run verify:ios`, and restore the bun gate afterwards. Every `ios-*` backlog item's acceptance criteria also name `bun run verify:ios`.
