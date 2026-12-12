# Test IAM fixture (handlers)

> #3356: IAM-dependent cases in `backend/handlers` no longer require a reachable beaconiam on the node.
> Implementation: `backend/handlers/testfixtures/iam_fake.go`; self-test: `iam_fake_test.go`.
> Division of labour with `docs/en/ops/test-db-lifecycle.md` (test DB lifecycle): this page covers IAM only.

## Background

`backend/services/iam.go` reads the base URL at **package initialization**:
`iamInternalURL = os.Getenv("BEACONIAM_INTERNAL_URL")`, and `GetIAMInternalURL()` falls back to
`BEACONIAM_EXTERNAL_URL` → `IAM_URL`. Therefore:

- `t.Setenv(...)` and `os.Setenv(...)` inside `TestMain` **cannot** change that package variable;
- only `services.SetIAMInternalURLForTesting(url)` works;
- on a node without ambient IAM, `NewIAMClient().baseURL` is empty, the client treats a relative path
  as an absolute URL, and every IAM-touching handler fails with
  `Post "/api/v1/auth/token": unsupported protocol scheme ""` (HTTP 500).

`testfixtures.StartFakeIAM(t)` is the single exit for that gap: an in-process `httptest.Server`
with zero network and zero provisioning.

## Fixture API

| API | Purpose |
|-----|---------|
| `StartFakeIAM(t, opts...) *FakeIAM` | start the stub and point the `services` IAM base URL at it; cleanup closes it and **restores the previous base URL** |
| `(*FakeIAM).WithRelations(userID, rels ...FakeRelation)` | seed user-org relations (`OrgID` required — empty panics; `Role` is the relation role, `FunctionalRoles` are capability codes) |
| `(*FakeIAM).Unhandled() []string` | `METHOD path` calls the stub received but did not cover (arrival order) |
| `(*FakeIAM).ResetUnhandled()` | clear the unhandled list (only for the self-test that probes an unknown path on purpose) |
| `(*FakeIAM).AssertNoUnhandled(t)` | assert nothing was unhandled; **cleanup runs it automatically** |
| `(*FakeIAM).Hits() map[string]int` | endpoint label → hit count (self-test / evidence) |
| `FakeIAMToken` | the fixed token issued by `/api/v1/auth/token` |

Relations are read-after-write: `POST /api/v1/users/{id}/roles` appends capabilities,
`DELETE …/roles/{code}` removes them, and the following `GET /api/v1/users/{id}` returns the updated set.
That makes the `HasFunctionalRole` read-then-write chain (technician create / enable-disable compensation
boundary) observable inside the fixture.

## Endpoint table

Any path outside the table returns **404** and is recorded in `Unhandled()`; a silent 200 is forbidden
because it would hide upstream drift.

| Endpoint (IAM side) | Method | Default response | Consumer |
|---|---|---|---|
| `/api/v1/auth/token` | POST | `{"access_token":"fake-iam-token","expires_in":3600,"token_type":"Bearer"}` | `GetClientToken` / `doRequest` |
| `/api/v1/users/{id}` | GET | `{"organizations":[{"id","role","functional_roles","is_active"}]}` (empty by default; `WithRelations` seeds it) | `GetUserRelations` / `HasFunctionalRole` / owner guards |
| `/api/v1/users/{id}/roles` | POST | 201 `{"ok":true}` (merged by `role_ids` + `org_id`) | `assignFunctionalRoles` |
| `/api/v1/users/{id}/roles/{code}` | DELETE | 200 `{"ok":true}` (remove by `?org_id=`) | `removeFunctionalRole` |
| `/api/v1/organizations/{id}/users/{uid}/bind` | PUT | 200 `{"code":20000}` | `BindUserToOrganization*` |
| `/api/v1/organizations/{id}/transfer-ownership` | POST | 200 `{"org_id":…}` | `TransferOwnershipWithToken` |
| anything else | * | **404** `{"error":"fake IAM: unhandled METHOD path"}` + recorded | drift detection |

`functional_roles` is emitted as **JSON text** (the production shape from
`COALESCE(functional_roles::text,'')`); the client's `parseIAMFunctionalRoles` accepts a native array too.

## Why empty values must be exported

`backend/.env` (host-local, untracked) carries a real `BEACONIAM_INTERNAL_URL`, and the `services`
package runs `godotenv.Load()` in `init()`. `godotenv` never overwrites an existing key, so neutralising
the ambient value requires exporting empty values explicitly:

```bash
export BEACONIAM_INTERNAL_URL=
export BEACONIAM_EXTERNAL_URL=
export IAM_URL=
```

`unset` alone is not enough (`.env` refills it), and exporting only one of them is not enough
(`GetIAMInternalURL` falls back to the next). The evidence runner `scripts/verify-3356.sh` always
exports the three empty values and reports `AMBIENT_IAM_ENV` = the number of still-non-empty ones,
which must be 0.

## Usage rules

- A new or modified handlers case that touches IAM **must bring its own stub** (`StartFakeIAM(t)` inside
  the fixture); never rely on the node's ambient IAM and never assume "CI has IAM".
- Fixtures must not relax assertions: they only restore the real request shape (relations, token,
  capabilities); expected values and error codes stay untouched.
- Cases that need relation roles (owner guards, relation read-back) must declare them via `WithRelations`
  instead of relying on defaults.
- When the assertion is about **what the client sent** (path/method/body), use `Hits()` / `Unhandled()`
  instead of writing another `httptest` copy of the endpoint table.
- `StartFakeIAM` mutates a **package-level** base URL: there is no `t.Parallel()` under
  `backend/handlers`, so it must not be used concurrently. Cases with their own `httptest` server
  (2546/2729 etc.) keep working — cleanup restores the previous base URL rather than clearing it.

## Boundaries

- The fixture only verifies the **client call shape** (path, method, body, order); it does **not** prove
  real beaconiam permission semantics (for example the OWNER ⊇ ADMIN bitmask or AssignRoles authorization).
  Real interop is covered by `backend/handlers/iam_integration_test.go` (`skipIfNoIAM`, explicit env);
  this fixture does not change that gate.
- The fixture provides **no catch-all 200**: an uncovered call is 404 + recorded, so "the handler started
  calling a new endpoint" cannot hide as green.
- The fixture provisions no service and no database (Owner authorization red line).

## References

- Upstream gap: #3356 (nine handlers cases were permanently red during #3340 acceptance for lack of local IAM)
- Precedents: #2457 ("only inject a fake IAM + keep assertions"), #2949 (2879 actor shape)
- Test DB lifecycle: `docs/en/ops/test-db-lifecycle.md`
- Fixture self-test: `backend/handlers/testfixtures/iam_fake_test.go`
