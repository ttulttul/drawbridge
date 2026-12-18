# Drawbridge

Press **⌘⇧L** in Chrome to fill one 1Password login. Check the full HTTPS destination in the
native picker, select an account and approve with Touch ID. With one match the picker goes
straight to Touch ID. You decide when to submit.

Opening a page does nothing. The extension has no content script registrations, page listeners,
site permissions, credential storage, network service or third-party dependencies. It uses
[activeTab](https://developer.chrome.com/docs/extensions/develop/concepts/activeTab) after
an explicit action. The Swift app runs for one request.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/picker-dark.png">
  <img src="Docs/picker.png" width="534" alt="Native picker displaying the complete HTTPS origin and three synthetic AWS accounts">
</picture>

**Local prototype.** Start with a throwaway Login. The destination page and Chrome can read a
filled password. The broker verifies Chrome's signature and the caller ID, but Chrome does not
independently attest the website to the broker. Always read the origin in the macOS window.
See [security model and protocol](SECURITY.md) before using it with real accounts.

## Install

You need macOS 14 or later with enrolled Touch ID, Google Chrome Stable 121 or later,
1Password for Mac and [1Password CLI 2](https://www.1password.dev/cli/get-started).
The build targets the Mac architecture it was compiled on. The CLI must be at
`/opt/homebrew/bin/op` or `/usr/local/bin/op`.

1. In 1Password, turn on **Settings → Developer → Integrate with 1Password CLI**.
   See [desktop integration](https://www.1password.dev/cli/app-integration) for setup.
2. Extract `Drawbridge.zip` and run **Install.command** from that folder. The installer
   verifies the app, copies the app and unpacked extension, and registers a per-user native host.
   It needs no administrator or Accessibility permission. Chrome launches the app when needed.
3. Open `chrome://extensions`, enable **Developer mode** and select **Load unpacked**.
   Press **⌘⇧G** in the folder chooser and enter
   `~/Library/Application Support/Drawbridge/Extension`.
4. Verify that Chrome displays extension ID `bhiijimlglfgfnpfmmdfillcfchomkjc`. Pin the
   action if you want a toolbar button. Assign another shortcut at
   `chrome://extensions/shortcuts` if needed. Chrome's
   [supported command keys](https://developer.chrome.com/docs/extensions/reference/api/commands#supported-keys)
   exclude backslash.
5. Focus the page of an HTTPS login with a visible username and password. Press **⌘⇧L** or
   click the action. Check the destination, use **↑** and **↓** then **Return**, or click an
   account. Use **Escape** to cancel. 1Password may also ask you to authorize CLI access.

To upgrade, run the new installer and reload the existing extension in Chrome. To remove it,
run **Uninstall.command** and remove the extension from `chrome://extensions`. Drawbridge
leaves Chrome's own password manager and any other extensions alone.

The default build uses ad hoc signing with the hardened runtime for local development. It has
no Developer ID or notarization. Build locally from reviewed source if Gatekeeper blocks a
download. Avoid weakening system protection to open a downloaded build.

## What fits

- Save the actual HTTPS login website on a **Login** item. Paths and queries in saved websites
  do not affect matching. Scheme, hostname and effective port must match. To add an origin,
  add another website to the same item in 1Password. Use ASCII or punycode hostnames.
- The first version requires a single password field and one identifiable username or email
  preceding it in the same form, or both without a form owner. Both must be visible, editable
  and unobstructed. An existing password or a different username stops the fill.
- Drawbridge skips iframes, split-step logins, shadow DOM, sign-up and password-change
  patterns, and forms with cross-origin submit destinations. It never saves, generates or
  submits passwords. It handles no cards, identities, passkeys or one-time codes.

## Build and test

Use Swift 6 with macOS Command Line Tools or Xcode. Tests also use Node.js 22+ and a recent
Chrome Stable supporting the DevTools Extensions domain. No package downloads are required.

| Command | Result |
| --- | --- |
| `make build` | Compile the native host for development |
| `make preview` | Open a separate SwiftUI demo with synthetic data and no vault access |
| `make snapshots` | Capture the AppKit picker in light and dark mode and two other states |
| `make test` | Run version, Swift, extension and AppKit checks |
| `make test-browser` | Test Chrome and native messaging in an isolated temporary profile |
| `make package` | Build the hardened app, installer, ZIP and SHA-256 checksum in `dist/` |
| `make verify` | Run all tests, build the ZIP and test install, update and removal in a temporary home |
| `make install` / `make uninstall` | Register or remove the host for your user |

To run one test, use `./Scripts/test-swift.sh --filter ConsentTests/biometricDenialNeverReadsItem`
or `node --test --test-name-pattern='reply must match' Tests/Extension/worker.test.mjs`.
The Swift test wrapper loads the Command Line Tools' own testing plugin when needed.

The CLI uses its default account. To pin a specific account, set `OP_ACCOUNT_ID` to the
26-character account ID when building. It becomes part of the signed Info.plist. Do not
distribute account-specific builds. Use `SIGN_IDENTITY` for an installed code-signing identity.

```sh
make package OP_ACCOUNT_ID='<account-id>' SIGN_IDENTITY='Developer ID Application: …'
```

Omit either setting when unnecessary. The package script only signs the app. Public distribution
also needs a reviewed extension distribution channel and macOS release signing and notarization.

## Versioning

Drawbridge starts at `0.1.0`. Run `make version` to read the current version from the
[Chrome manifest](Extension/manifest.json). Packaging copies it into both macOS bundle
version fields before signing.

For an ordinary PR, leave the version alone. After the PR merges into `main`, GitHub Actions
commits the next patch version, for example `0.1.9` → `0.1.10`. Extra commits, re-running the
workflow and closing an unmerged PR do not consume another version.

For a larger change, run one of these commands on the PR branch and commit the manifest
alongside the change. The merge keeps the chosen version at patch zero.

| Command | Example |
| --- | --- |
| `make bump-minor` | `0.1.9` → `0.2.0` |
| `make bump-major` | `0.1.9` → `1.0.0` |

The [version workflow](.github/workflows/version.yml) needs permission to push to `main`.
If a push fails, rerun that merged PR's workflow. Each automated version commit records
the merge it counted. Run `make test-version` to exercise these rules in temporary repositories.

## Releases

After the version workflow finishes, the [release workflow](.github/workflows/release.yml)
checks out the latest `main`, runs `make verify` and publishes `Drawbridge.zip` with its
SHA-256 file as GitHub release `v<version>`. It skips a version that already has a release
or tag. If several merges land close together, it releases only the newest version. To
publish by hand, run the workflow from the Actions tab. Release builds are ad-hoc signed and
not notarized.

## If nothing fills

- A brief **!** on the toolbar means the page, form, document or native host was unavailable.
  Check the extension ID, reload after updates, focus the website, and make sure both inputs
  are in view. Chrome blocks scripting on some pages.
- [No matching logins](Docs/no-match.png) means no eligible HTTPS website matched in the
  selected account's list. Check the hostname, port, login category and account.
- If CLI access fails, open the desktop app, check the integration and verify that `op --version`
  reports version 2. On macOS 27, see 1Password's
  [shared data permission guidance](https://www.1password.dev/cli/app-integration#if-you-see-no-accounts-configured-on-macos-27-golden-gate).
- If the tab, document, window, credentials or form changed, start again from the intended page.
  Drawbridge never retries a secret transfer automatically.

## Verification boundaries

Automated tests use synthetic credentials. They exercise live Chrome, native message framing,
signed caller checks, real DOM behavior, the Swift policy with simulated consent and CLI data,
and the actual AppKit picker. When the CLI is installed, a test validates its signature and
runs only `op --version`. The test host and preview stay out of the packaged app.
[Manual acceptance steps](SECURITY.md#manual-acceptance) cover real desktop authorization and
Touch ID. A passing suite cannot establish that those local prompts work on a given Mac.

[MIT license](LICENSE)
