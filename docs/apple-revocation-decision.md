# Apple authorization revocation

## Decision, 2026-12-29

The product owner chose to stay CloudKit-only. No revocation service is
authorized. Deletion no longer waits for revocation:

1. The user re-authenticates with Apple, and all account data is deleted.
2. The app clears its credentials and returns to the signed-out screen.
3. If Apple does not confirm that access is revoked, the app shows how to remove
   Sundee Fundee under Sign in with Apple. It never claims that this happened.
4. If the app is interrupted after data deletion, the next launch finishes
   without another Apple sign-in.

Basis: [TN3194](https://developer.apple.com/documentation/technotes/tn3194-handling-account-deletions-and-revoking-tokens-for-sign-in-with-apple)
says an app without tokens must still fulfil the deletion and direct the user to
revoke manually. **Remaining risk:** its wording covers apps without a token *or
authorization code*, and this app does receive a code. App Review could ask for
the REST API, so explain the design in the review notes.

The sections below are the original 2026-11-14 proposal, kept for reference.
Where they say deletion stays pending, this decision replaces them.

## Original proposal

Status: **Superseded by the decision above.** Written 2026-11-14.
Owner: product/privacy owner and Apple Developer account owner.
Blocks automatic SF-004 acceptance. No new service is authorized by this note.

## Why the native client cannot implement the REST flow securely

Apple's `/auth/revoke` requires `client_id`, a signed `client_secret`, and an
**access or refresh token**, not an authorization code. Obtaining those tokens
requires authorization-code exchange at `/auth/token`. The signing private key
cannot be kept secret in an app, App Group, Keychain shipped with the app,
CloudKit public/private record, or downloadable configuration. A private
CloudKit database is not a trusted execution environment.

The invalid inherited request stays removed. No signing key, client-secret JWT,
or revocation service has been added. Tests that mock success prove coordination
only. `.transferred` credential state is not evidence of revocation.

## Options and decision

| Option | Constraint impact | Outcome |
| --- | --- | --- |
| Keep CloudKit-only; manual Apple Account authorization removal and retry | None | Current fail-closed interim behavior; automatic deletion remains blocked |
| Narrowly scoped trusted revocation service | Explicit exception to no external backend/service | Recommended **only if automatic revocation is required** |
| Embed a key/secret, publish one through CloudKit, or send codes to `/auth/revoke` | Insecure | Rejected |

**Decision requested:** choose the interim limitation or authorize a separately
reviewed revocation-only service. If approving the latter, record hosting,
operator, budget, key custodian, retention/deletion policy, abuse controls,
incident owner and privacy disclosure changes before implementation. CloudKit
remains the only training/sync backend; the exception must not become a general
user-data service. Approval of this document alone is not deployment approval.

## Concrete service design to review if the exception is approved

1. Device persists deletion intent and freezes private/public writes and local
   stores. Fresh Apple authorization must match the intended Apple subject.
2. Start a revocation operation using a server-issued one-use challenge/nonce,
   fresh Apple identity token and authorization code over TLS. Server verifies
   Apple's signature/JWKS, issuer, exact allowlisted audience, expiration,
   nonce, subject and code/token binding. Do not confuse Apple subject with
   iCloud/CloudKit identity. No arbitrary client ID, redirect URL or owner supplied
   by a caller is trusted.
3. Server exchanges the short-lived code promptly at `/auth/token`, using the
   matching native App ID and an ES256 client-secret JWT signed server-side.
   Keep private keys in managed secret/key infrastructure with restricted access,
   rotation and expiry alerts. Never return signing material or Apple refresh
   tokens to the device. Do not wait for potentially lengthy CloudKit deletion
   before exchanging a short-lived code.
4. Persist an idempotent operation bound to subject, nonce, device recovery
   capability and deletion-intent ID. Encrypt the minimum token material at rest.
   The device durably stores the opaque operation ID/recovery capability in
   Keychain; neither belongs in exports or diagnostics.
5. Device performs CloudKit/local cleanup and persists `dataDeleted`. It then
   requests revocation for that bound operation. The service is not given
   CloudKit access and does not claim to prove training data deletion.
6. Server invokes `/auth/revoke` with the actual token and validates HTTP status.
   Apple documents 200 for revoked or previously invalidated tokens. Network
   timeout/5xx/ambiguous exchange is **pending**, not success; authentication/
   configuration errors need actionable operator handling. Do not blindly reuse
   a consumed code after an ambiguous exchange; recover the operation or require
   fresh authorization.
7. Device clears local credentials/intent only after successful data cleanup and
   a verified TLS response/status bound to that subject and operation. Relaunch
   can query/resume the same operation; repeated requests must not affect another
   subject. Failed revocation leaves the app's deletion intent frozen.
8. Erase token material on success; retain only bounded, non-sensitive
   operational evidence for an owner-approved TTL. Expire abandoned operations
   with explicit reauthorization recovery. No codes, identity tokens, refresh
   tokens, capabilities, Apple subject or health data in ordinary logs.

Before approval, threat-model replay, stolen recovery capabilities, confused
deputy attacks, nonce races, key compromise, rate limiting and account transfer.
Define integration behavior when authorization is manually removed or a
credential-state lookup is unavailable. Do not treat a transient lookup failure
as revocation.

## Required acceptance before enabling automatic completion

- Staging-only valid/expired/reused code, wrong audience/subject/nonce and invalid
  signature tests; unauthenticated and cross-operation access rejected.
- Token exchange failure/timeout, revoke 400/5xx/timeout, duplicate requests,
  crash before/after each durable transition, key rotation and expired secret.
- Device interruption after cleanup but before revoke acknowledgement; resume
  without restoring records or misreporting completion.
- Real authorized test account evidence that Apple authorization is removed.
- Privacy/security review, runbook and monitoring without secrets, owner approval.

## Current manual fallback (not automatic revocation acceptance)

After data cleanup, production retains `dataDeleted` intent and explains manual
removal of Sundee Fundee under Apple Account → Sign in with Apple. Retry checks
credential state: `.revoked`/`.notFound` can finish local credential cleanup;
`.authorized`, `.transferred`, lookup failure or unsupported future native states
cannot independently prove revocation. Unsupported native states throw a lookup
failure rather than becoming `.notFound`; see the
[native-state audit](phase-2-native-credential-audit.md) for failure-first adapter
and deletion-composition evidence. Apple settings/device propagation still need real-device validation.
Do not advertise SF-004 or the release as complete on this basis.

## Sources

Reviewed 2026-11-14 directly from Apple documentation (Gemini MCP unavailable):

- [Token revocation](https://developer.apple.com/documentation/signinwithapplerestapi/revoke-tokens)
  and its documentation JSON: required parameters, token types, 200 semantics.
- [Generate and validate tokens](https://developer.apple.com/documentation/signinwithapplerestapi/generate-and-validate-tokens)
- [Creating a client secret](https://developer.apple.com/documentation/accountorganizationaldatasharing/creating-a-client-secret)
- [Account deletion guidance](https://developer.apple.com/support/offering-account-deletion-in-your-app/)
