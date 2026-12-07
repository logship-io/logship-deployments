# Logship + Keycloak SSO (single-node)

Single-node Logship deployment with OIDC single sign-on provided by a pre-seeded Keycloak realm. Intended for local development, demos, and manual SSO testing.

All services use `network_mode: host`, so browser, backend, agent, and Keycloak all agree on `http://localhost:<port>` for every URL — no hostname trickery, no hosts-file edits.

## Services

| Service            | Port  | Purpose                                                     |
| ------------------ | ----- | ----------------------------------------------------------- |
| `logship-keycloak` | 8080  | Identity provider (Keycloak 26.1.4, dev mode)               |
| `logship-database` | 5000  | Backend API + database                                      |
| `logship-frontend` | 8000  | Web UI                                                      |
| `logship-agent`    | 49999 | Health/metrics agent shipping into the backend              |

## Prerequisites

- Podman or Docker with compose support
- Host networking support (Podman Desktop on Windows/WSL2 and Docker on Linux both work; Docker Desktop's `network_mode: host` has caveats — see below)

## Running

```powershell
# From the repo root
podman compose -f .\src\compose\sso-keycloak\compose.yml pull
podman compose -f .\src\compose\sso-keycloak\compose.yml up
```

First boot takes ~30s while Keycloak imports the `logship` realm. The backend waits on Keycloak's `/health/ready` before starting.

To stop:

```powershell
podman compose -f .\src\compose\sso-keycloak\compose.yml down
```

To wipe persisted state (database + Keycloak H2 store):

```powershell
podman compose -f .\src\compose\sso-keycloak\compose.yml down -v
```

## Logging in with SSO

1. Open <http://localhost:8000>
2. Click the SSO login option — you will be redirected to Keycloak at `http://localhost:8080`
3. Use one of the pre-seeded users:

   | Username                | Password   | Notes                         |
   | ----------------------- | ---------- | ----------------------------- |
   | `admin@logship.local`   | `password` | Seeded via realm import       |
   | `user@logship.local`    | `password` | Seeded via realm import       |

4. After the redirect back to Logship, the backend auto-provisions the user into the "Default Account" (`00000000-0000-0000-0000-000000000001`). This is controlled by `backend.services.accountsService.oauth.createDefaultUser: true` in `config/logship-database/appsettings.json`.

### Granting permissions via SSO claims

Configured under `backend.services.accountsService.oauth.claimMappings` — a list of rules that grant Logship permissions when a token carries a matching claim value. Each rule has:

- `claimType` — the JWT claim to inspect (e.g. `email`, `groups`, `roles`).
- `values` — the claim values that trigger the rule (case-insensitive match).
- `permissions` — Logship permission names to grant when the rule matches. Names must come from `AuthPermissions` (e.g. `Logship.Global.Admin`).

Example (seeded in this compose) — grant global admin by either email or Keycloak group:

```jsonc
"claimMappings": [
  { "claimType": "email",  "values": ["admin@logship.local"], "permissions": ["Logship.Global.Admin"] },
  { "claimType": "groups", "values": ["logship-admins"],      "permissions": ["Logship.Global.Admin"] }
]
```

Any permission referenced by any mapping is considered "managed by SSO": it is added on login when a matching rule fires and removed on login when none do. Permissions not listed in any mapping are left alone, so manual assignments via the admin UI are preserved. The seeded realm puts `admin@logship.local` in the `logship-admins` group and emits `groups` into the id/access tokens via the `oidc-group-membership-mapper`.

### How the OAuth flow is wired

- Client type: **public** OIDC client `logship-web` with PKCE + standard flow
- Redirect URIs: `http://localhost:8000/*`, `http://localhost:3000/*` (CRA dev server)
- Audience mapper injects `logship-web` into the `aud` claim so the backend's `validAudiences` check passes
- Backend validates the ID token against:
  - Issuer: `http://localhost:8080/realms/logship`
  - Audience: `logship-web`
  - Scope: `openid profile email`

## Running the backend in debug mode

Because host networking is used, you can simply stop the containerized backend and run it natively — the rest of the stack keeps shipping to `localhost:5000` without any config change.

1. Stop just the backend container:

   ```powershell
   podman compose -f .\src\compose\sso-keycloak\compose.yml stop logship-database
   ```

2. Run the backend from `Logship-Backend` in debug / `dotnet run`. The backend's default `src/Logship/Host/ConsoleHost/appsettings.json` already listens on port 5000 and provisions account `00000000-0000-0000-0000-000000000001`, matching what the frontend and agent expect.

3. If you want SSO to work against the debug backend, flip its own OAuth section to match this compose (or override via `LS_CONFIG_PATH` / env vars):

   - `siteRoot` → `http://localhost:8000`
   - `backend.services.accountsService.oauth.enable` → `true`
   - `.providers[0].enable` → `true`
   - `.providers[0].clientId` → `logship-web`, `.providers[0].scope` → `openid profile email`
   - `.providers[0].authority` / `.providers[0].validIssuers[0]` → `http://localhost:8080/realms/logship`
   - `.providers[0].metadataAddress` → `http://localhost:8080/realms/logship/.well-known/openid-configuration`
   - `.providers[0].authorizeEndpoint` / `.providers[0].tokenEndpoint` / `.providers[0].deviceEndpoint` → the `localhost:8080/realms/logship/protocol/openid-connect/*` URLs
   - `.providers[0].validAudiences` → `["logship-web"]`, `.providers[0].requireHttpsMetadata` → `false`

4. Browse to <http://localhost:8000> as usual.

## Keycloak admin console

- URL: <http://localhost:8080>
- Admin user: `admin` / `admin`
- Realm: switch from `master` to `logship` using the dropdown top-left

Common tasks (Users → Add user, assign password on the Credentials tab). New users created in Keycloak will be auto-provisioned into the "Default Account" on their first Logship login.

## Customizing

- **Realm, client, seed users** — `config/keycloak/logship-realm.json`. Changes take effect on the next `up` with a fresh volume (`down -v` first), since `--import-realm` is a one-shot at realm-creation time.
- **Backend OAuth config** — `config/logship-database/appsettings.json` under `backend.services.accountsService.oauth`. Restart `logship-database` after edits.
- **Frontend** — `config/logship-frontend/appsettings.json`. `OAuthRedirectPath` must point at the app's OAuth callback route (`/login/oauth/redirect`) and match a registered Keycloak redirect URI. Redirecting to `/login` alone loops back to the login page because only `/login/oauth/redirect` exchanges the code for a token.
- **Default account GUID** — `00000000-0000-0000-0000-000000000001` (same as the dev backend's default so you can swap in a debug build seamlessly). If you change it, update `backend.services.accountsService.oauth.defaultUserAccount`, `backend.services.setupService.accounts[].accountId`, the frontend's `MetricsInflowAccount`, and the agent's `Output.account`.

## Troubleshooting

**`network_mode: host` on Docker Desktop for Windows/macOS.** Docker Desktop runs containers in a Linux VM and `host` networking binds to that VM, not the Windows/Mac host. If you're on Docker Desktop, either switch to Podman Desktop (which uses WSL2 with port mirroring) or remove `network_mode: host` from `compose.yml` and add explicit `ports:` mappings plus an `extra_hosts: host.docker.internal:host-gateway` trick on the containers that need to reach the host.

**`docker-credential-desktop` missing when pulling.** Edit `%USERPROFILE%\.docker\config.json` and remove the `"credsStore": "desktop"` line. The public images don't need auth.

**Backend crash-loops with `Permission denied` on `/logship/logship-system-info.json`.** Rootless Podman named-volume ownership mismatch. The compose already sets `user: "0:0"` on `logship-database` to avoid this; if you removed it, add it back or `down -v` to recreate the volume.

**Browser shows "Invalid redirect URI" from Keycloak.** Your access URL for the frontend doesn't match the realm's `redirectUris`. Either access via `http://localhost:8000` or add your hostname to `config/keycloak/logship-realm.json` and recreate with `down -v && up`.
