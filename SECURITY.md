# Security model

## One action, one login

1. Only `chrome.action.onClicked` can start a fill. Chrome routes the keyboard action through
   that event. A one-off script in the isolated world inspects the main frame. It returns only
   eligibility. Chrome provides the document ID and the tab URL. No site URL path, query,
   field value, form content or vault reference is sent to the native app.
2. The worker opens a single [Native Messaging](https://developer.chrome.com/docs/extensions/develop/concepts/native-messaging)
   port, sends one request and closes the port on the first response or timeout. An open native
   port [keeps the MV3 worker alive](https://developer.chrome.com/docs/extensions/develop/concepts/service-workers/lifecycle)
   during interaction. The worker ignores concurrent actions. There is no resident broker.
3. The app checks its extension-origin argument and the running direct parent's Apple code
   signature against Google Chrome Stable and team EQHXZ8M8AV. Chrome must be frontmost when
   the flow starts. The host revalidates the caller after Touch ID and before responding.
4. Swift reads Login summaries using `op item list --categories Login`. It filters websites
   locally. The picker shows only matching logins and the complete canonical HTTPS origin.
   It uses the summary's username hint when present and otherwise shows the vault name.
5. A fresh LAContext requires
   [biometric-only authentication](https://developer.apple.com/documentation/localauthentication/lapolicy/deviceownerauthenticationwithbiometrics)
   with Touch ID. Reuse is set to zero. There is no broker password or watch fallback. The
   system prompt names the destination. Failure or cancellation stops the request.
6. Swift retrieves the selected Login by item ID and vault ID. A single full JSON snapshot
   lets it verify the vault, item ID, version, display information, category and matching
   website alongside the fields. Restricting `op item get` to two labels would omit those
   checks. The CLI may return other fields to native memory. Only one username and one
   concealed password with the correct purposes can cross the pipe. The username must agree
   with any nonempty hint shown in the picker.
7. The worker validates the response and rechecks the original active tab and last-focused
   window, current origin, document ID and form. It briefly allows macOS to return focus
   after the picker closes. It never activates a browser window. Only the last injection
   receives credentials. It targets the exact Chrome
   [document ID](https://developer.chrome.com/docs/extensions/reference/api/scripting#type-InjectionTarget).
   The injected function checks the top frame, focus, visibility, exact origin, field state,
   form destinations and expiry again. Both writes precede the input and change events.
   The extension never clicks Submit, sends Enter or calls a form submission method.

## Origins and forms

`https://example.com/a` and `https://EXAMPLE.COM:443/b` on saved items authorize
`https://example.com`. HTTP, sibling or child hosts, different non-default ports and
suffix lookalikes do not match. The request must already have Chrome's canonical spelling.
User info, wildcards, trailing dots, non-ASCII host labels, malformed authorities, legacy
IPv4 spellings and IPv6 zone IDs are refused. The parser favors rejection when ambiguous.

Drawbridge supports a conservative subset of login forms. It checks that fields belong to
the same form, that the password is empty and that no conflicting username is present.
A username autocomplete hint is preferred. The extension also recognizes email controls
and common login identifiers. It checks rendered geometry, hit testing, CSS visibility,
opacity, inert ancestors and disabled or read-only state. These checks can reject valid
sites. They cannot establish that a site is honest.

## Wire format

Each message consists of a 32-bit byte count in native byte order followed by UTF-8 JSON.
The broker accepts one flat ASCII object with exactly four unescaped string fields, up to
2,048 bytes. It rejects unknown operations, duplicate or extra keys, invalid IDs and
noncanonical origins. A second message or a disconnected input cancels the transaction.
The request ID is a lowercase UUID. Chrome document IDs are 32 hex characters, with UUID
spelling also accepted.

```json
{
  "operation": "requestFill",
  "origin": "https://example.com",
  "requestId": "d9a41b72-4c39-4854-b380-b1be7211f619",
  "documentId": "2A4002C0EA59AEC41A21F1DA7B371BC8"
}
```

A successful reply echoes both IDs and the origin. It contains only the selected credentials
and timing information in addition to that binding. The issue time is Unix milliseconds.
The worker accepts a lifetime of exactly three seconds, measured from issuance in Swift.
Future timestamps and late replies fail. Expiry is checked again inside the destination
document immediately before the writes.

```json
{
  "requestId": "d9a41b72-4c39-4854-b380-b1be7211f619",
  "documentId": "2A4002C0EA59AEC41A21F1DA7B371BC8",
  "origin": "https://example.com",
  "username": "dev@example.test",
  "password": "synthetic-example",
  "issuedAtMs": 1797552000000,
  "expiresInSeconds": 3
}
```

A denial returns `{}`. Untrusted callers, malformed requests and some transport failures
receive no frame. No error detail or account list goes to Chrome. Message lengths are
bounded. The host allows 8 seconds for startup input, 45 seconds per CLI process and
120 seconds for the interaction. It exits after one response, with a final process alarm
in case of a stall. The worker disconnects after 125 seconds.

## Residual risks

- The extension ID is a routing allowlist. The [manifest key](https://developer.chrome.com/docs/extensions/reference/manifest/key)
  is public and can be copied into another unpacked extension. It does not authenticate
  the extension source. The parent signature establishes Chrome's identity. The broker
  still relies on the extension for the reported origin, document and user gesture.
  Verify the exact destination in the native window, including subdomain and port.
- The response binding and three-second rule are enforced by the honest worker. Malware
  inside Chrome could lie about the destination or keep the returned password. A compromised
  page, another extension with page access, or a site reacting to input events can read
  or submit filled values. Drawbridge cannot revoke a value once delivered to the DOM.
- The signed CLI is invoked through Foundation Process at an allowlisted, resolved path.
  Its Developer ID must match com.1password.op and team 2BUA8C4S2C. The broker supplies a
  minimal environment with desktop integration enabled, disables the CLI cache, uses private
  stdout, and sends stdin and stderr to the null device. No session, service-account token,
  secret reference, shell command or browser-selected CLI option is accepted.
- The CLI sees account-wide login summaries and may prompt separately. Its
  [authorization model](https://www.1password.dev/cli/app-integration-security) has a renewable
  ten-minute inactivity period. The per-fill Touch ID check is enforced by this broker.
  Exiting the broker does not promise to revoke the CLI's wider session. 1Password can
  maintain its own activity history and synchronize with its service.
- The broker disables core dumps, clears temporary byte buffers where practical, avoids
  credentials in logs, files and arguments, and terminates promptly. Swift, Foundation,
  Chrome and JavaScript may copy strings. Secure erasure of every copy is not guaranteed.
- The user-writable installation, the Mac user session, 1Password, the broker and the OS
  are trusted. A local attacker with write access could replace the host registration,
  unpacked code or executables. The path check on the CLI cannot eliminate a malicious
  local replacement between signature verification and launch. Ad hoc signing provides
  no publisher identity. Obtain a security review before production use.

## Manual acceptance

Use a disposable test Login and a controlled HTTPS page. Keep real passwords out of test
artifacts and diagnostic logs. Do not disable macOS security protections.

1. Add two test Login items for the exact website, use different usernames and keep the
   page's username and password inputs empty. Visit or reload without invoking the extension.
   Expect no prompt, field overlay, fill or Drawbridge process.
2. Invoke the action. Allow 1Password's CLI authorization if expected. Check the full origin,
   use the arrow keys, press Return and cancel Touch ID. Both inputs should remain empty.
3. Repeat, select the other account and approve Touch ID. Verify only that login is filled.
   The form must remain unsubmitted. Repeat immediately to verify fresh Touch ID.
4. Remove one test association and repeat. The one-match path still requires Touch ID.
5. Repeat while reloading, changing tabs, changing windows or disabling the password input
   before approval. Expect no fill. Test a subdomain and a non-default port separately.
6. Lock 1Password and check the CLI authorization flow. Disable or cancel Touch ID and verify
   there is no alternate fill path. Verify that the broker exits and the next explicit
   invocation starts a new process.
