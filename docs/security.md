# Security Reference

This document describes Swirl Demo App's implemented security posture, trust boundaries, and limitations. It is a reusable baseline, not a compliance certification or a substitute for threat modeling the application created from this template. [Threat Model](threat-model.md) applies STRIDE to the reference flow and the delivery path and lists the threats these controls leave open.

## Security Posture Summary

Implemented controls:

- Keycloak OpenID Connect identity provider
- Authorization Code flow with PKCE `S256`
- public SPA client with no browser-held client secret
- disabled password-grant flow
- Spring Security OAuth2 JWT resource servers
- stateless bearer-token APIs
- authentication required for application APIs in every deployed environment
- Angular route guard and bearer-token interceptor
- narrow CORS policy
- body/path/query validation and explicit DTO boundaries
- Problem Details responses that do not expose stack traces
- fail-fast conflict checks plus database constraints
- per-principal/IP in-process rate limiting, plus opt-in per-visitor throttling at Traefik
- request-ID validation and correlation
- H2 console disabled and disallowed in production
- HTTPS-only public ingress
- only exact health-summary routes exposed publicly; other Actuator endpoints remain private
- Vault and External Secrets for deployed credentials
- non-root, read-only, capability-dropped containers
- network restrictions for application ingress
- security integration tests for anonymous and JWT-authenticated requests, plus an authorization matrix for roles

Important limitations:

- one role-gated operation (deleting users) and no ownership rules; deployed realms do not grant the role yet
- no distributed rate limit: edge throttling is off by default and counts per Traefik pod
- no bot challenge in the template; it belongs to the Cloudflare zone
- API documentation is public unless an environment turns it off
- Prometheus endpoint is unauthenticated inside the cluster
- no application field encryption/KMS example
- no data export, erasure, anonymization, or retention workflow
- no automated SAST, DAST, or SBOM signing in GitLab CI
- Kafka transport/authentication is supplied by the environment and the local demo is plaintext

## Trust Boundaries

```mermaid
flowchart LR
    browser[Untrusted browser] --> edge[Cloudflare / TLS ingress]
    edge --> web[Angular + NGINX]
    browser --> idp[Keycloak]
    browser --> api[Spring resource servers]
    idp --> api
    api --> pg[(PostgreSQL)]
    api --> redis[(Redis)]
    api --> kafka[(Kafka)]
    vault[Vault / External Secrets] --> api
    prometheus[Prometheus] --> api
```

Security assumptions:

- Cloudflare and Traefik Ingress provide the public edge and TLS path.
- Keycloak is authoritative for authentication and credential policy.
- APIs independently validate access tokens; frontend guards are not a security boundary.
- PostgreSQL is authoritative for application data.
- Kafka records are untrusted input at consumer boundaries even when produced internally.
- Redis is a cache only and must not hold unique authoritative state.
- Vault and cluster secret delivery are trusted platform services.

## Authentication Flow

Production browser flow:

1. Angular validates `/runtime-config.json` and loads discovery from its configured Keycloak URL and realm.
2. The login button starts Authorization Code flow.
3. Keycloak authenticates the user.
4. PKCE binds the returned authorization code to the initiating browser.
5. Angular obtains an access token and tracks auth state.
6. `authGuard` allows protected routes after authentication initialization.
7. `authInterceptor` adds `Authorization: Bearer <token>` to API requests, excluding Keycloak `/auth/` requests.
8. Each Spring resource server validates signature, issuer, time claims, and token structure through the configured JWK set.

The production browser client is owned by this repository in
`infra/keycloak/production-client.json`; the [deployment guide](deployment.md#production-identity)
describes its idempotent provisioning. The platform supplies the shared realm
and user lifecycle.

Disposable local realm controls in `infra/keycloak/realm.json`:

- `sslRequired: external`
- registration disabled
- public `swirlapp-web` client
- standard flow enabled
- direct access grants disabled
- PKCE method `S256`
- explicit disposable local and container redirect origins
- one disposable demonstration user

The realm also contains a confidential `swirl-demo-app-smoke` service-account client with a public demo secret. Treat it exactly like the sample user credentials: safe only in the disposable example realm, never as a production secret.

## Password And Credential Handling

Passwords never pass through `swirlapp-user`, `swirlapp-order`, PostgreSQL application tables, Redis caches, Kafka events, or API DTOs.

Keycloak owns:

- password hashing
- credential storage
- login policy
- account lockout/brute-force policy when configured at the realm level
- signing keys and token issuance

Rules for adopters:

- configure real realm password and brute-force policies outside the disposable export
- require temporary or generated passwords for bootstrap users
- remove demo clients/users from production realms
- never log passwords, authorization codes, access/refresh tokens, or client secrets
- rotate identity-provider keys and secrets through managed procedures

Do not add a password field to the Swirl Demo App `User` entity merely because it has a username/email. Authentication identity and demonstration application profile are separate concerns.

## Backend Authorization

With `app.security.enabled=true`, the services permit these without a bearer token:

- `/actuator/health/**`
- `/actuator/info`
- `/actuator/prometheus`
- `/api/docs/**`, `/api/swagger-ui/**`, `/swagger-ui/**`, and each service's OpenAPI document, while `APP_API_DOCS_ENABLED` is `true`

Every other request requires authentication.

`APP_API_DOCS_ENABLED` is the production switch for API documentation. The default profile and the local Compose stack publish it; the `uat` and `prod` Spring profiles default to `false`, which turns SpringDoc off and leaves the documentation paths behind authentication. Deployed environments set it from the `apiDocs` [environment setting](deployment.md#add-or-reconfigure-this-repository), which also hides the frontend's API link. Each OpenAPI document names the running release, so turning the documents off also keeps that version private.

Ingress exposes API documentation and the exact `/health/user` and `/health/order` health summaries used by CI. Other Actuator routes, including metrics, remain private to cluster services.

Every other request needs an authenticated caller, and one operation also needs a role:

- `RealmRoleAuthoritiesConverter` (in `swirlapp-common`) grants each Keycloak realm role in the token's `realm_access.roles` claim as a `ROLE_<role>` authority, next to the default `SCOPE_<scope>` authorities. It applies whenever `app.security.enabled` is `true`, which also turns on `@PreAuthorize`.
- `DELETE /api/users/{id}` carries `@PreAuthorize("@userAccess.canDeleteUsers(authentication)")`. `UserAccess` passes callers holding the realm role named by `APP_SECURITY_ROLES_USER_ADMIN`; while that variable is blank, any authenticated caller may delete. A denied call returns a `403` Problem Details response and an `authorization.denied` audit entry, and never reaches the service.
- Local Compose sets `APP_SECURITY_ROLES_USER_ADMIN=user-admin`, and the disposable realm grants `user-admin` to its demonstration user.

Deployed environments leave the variable blank, so any signed-in user may delete users there (the owner's decision of 2026-10-14): the shared realm has no such role, and the production client leaves the `roles` scope out of its tokens. Requiring the role there needs the role in the realm, the `roles` scope (or an equivalent mapper) on each environment's web client, and the role assigned to the right people before the variable is set.

Put rules that need configuration or data behind a bean such as `UserAccess` rather than a literal `hasRole(...)`, so a test can call them directly and the expression stays readable. There are no ownership rules: the demonstration domain has one shared directory and order space. A real application must add resource-specific authorization before storing multi-user data.

`app.security.enabled=false` is the developer escape hatch. It is the default profile behavior and must not be enabled in an internet-facing environment.

## Frontend Route Protection

Protected routes:

- `/users`
- `/orders`

Public route:

- `/login`

The guard waits until discovery/login initialization completes before deciding whether to allow or redirect. This avoids treating a still-loading session as anonymous.

Route guards are navigation behavior only. Attackers can call APIs without loading the SPA, so Spring Security remains authoritative.

## API Input And Output Controls

Requests use typed DTOs with Jakarta Validation:

- required/length/pattern/email constraints for user creation
- positive user/product IDs for order creation
- positive path IDs
- bounded collection limits
- malformed JSON/type handling
- request bodies of at most 64 KB (`APP_REQUEST_SIZE_MAX`), so oversized JSON is never buffered or parsed beyond the limit:
  - a larger declared `Content-Length` gets `413` before any byte is read
  - a chunked JSON or other body is counted while it is read and gets `413` once it passes the limit, whether a controller or a filter reads it
  - a form or multipart body without a declared length gets `411`, because Tomcat parses those through its own stream and no endpoint accepts them
  - the rejection carries the service's CORS headers, so the browser client can read it
  - the ingress keeps its own 10 MB limit (`swirl-demo-app-upload-limit`) in front

Responses use explicit DTOs and omit:

- entity implementation details
- `createdBy` and `lastModifiedBy`
- optimistic-lock `version`
- persistence relationships/proxies

Problem Details expose stable status/title/detail and validation maps. Unexpected errors return a generic message while the server logs the exception. Database conflicts do not echo SQL or the rejected record.

`X-Request-Id` accepts only `[A-Za-z0-9._:-]` up to 100 characters; unsafe values are replaced with a UUID. This prevents log/JSON injection through the correlation identifier.

## CORS

Configured behavior:

- allowed origins from `app.cors.allowed-origins`
- methods: `GET`, `POST`, `PUT`, `DELETE`, `OPTIONS`
- request headers: `Authorization`, `Content-Type`
- credentials disabled (bearer tokens are sent in the `Authorization` header, not cookies)
- one-hour preflight cache
- exposed headers: `Location`, `X-Request-Id`, rate-limit headers, `Retry-After`

Default local origin: `http://localhost:4200`.

Each deployed environment provides its exact allowed origin list. Do not introduce `*` in deployed environments.

## CSRF And Sessions

Backends use stateless bearer authentication and disable CSRF. They do not use a server-side browser session cookie for application APIs. Both service security integration tests verify that cookies and a pre-authenticated HTTP session cannot authorize a write, while a bearer-authenticated write succeeds without a CSRF token or session cookie.

This choice is correct only while API authentication remains in an `Authorization` header rather than an automatically attached application cookie. If the template moves to a backend-for-frontend or cookie session, revisit CSRF protection, SameSite, Secure, HttpOnly, and session fixation controls.

Keycloak maintains its own login session and has separate cookie/security responsibilities.

## Rate Limiting

Production enables a fixed 60-second window:

- key: authenticated principal, otherwise the validated visitor IP
- default: 120 API requests per minute
- scope: `/api/**`, excluding OPTIONS and documentation paths
- bounded client map with expired-entry cleanup and overflow protection
- response budget headers on accepted requests
- `429` Problem Details plus `Retry-After` after exhaustion

Both API Deployments set `APP_RATE_LIMIT_TRUSTED_PROXY_CIDRS` to the ingress pod
network. Onboarding renders this from `TRUSTED_PROXY_CIDRS` (default: the platform
pod CIDR); other deployments trust no proxy by default. The rate filter reads
the original socket and forwarding chain before Spring's request-wrapper view.
For a trusted ingress, Cloudflare appends the visitor and Traefik appends its
edge or Tunnel loopback peer, so the penultimate address identifies the visitor.
A single sanitized address also supports direct and legacy ingress requests.
Visitor-supplied prefixes, `Forwarded`, `X-Real-IP` and `CF-Connecting-IP` cannot
select the rate bucket. Malformed chain tails fall back to the original socket.
Keep Traefik's XFF appending enabled; review this contract for other proxy paths.

Limitations:

- counters are local to one JVM
- restarts reset counters
- replicas do not share usage
- it is not a volumetric DDoS defense
- proxy identity correctness depends on the trusted forwarded-header/ingress path

Use [edge throttling](#edge-throttling), Cloudflare, or a shared distributed limiter for wider enforcement. Keep the application filter as defense in depth.

### Edge Throttling

An environment can also throttle each visitor at Traefik, before a request
reaches an application pod. It is off by default. Set `edgeRateLimit` in that
environment's [settings](deployment.md#add-or-reconfigure-this-repository), for
example `{"average": 50, "burst": 100}`. The renderer then chains the
`swirl-demo-app-rate-limit` Middleware ahead of `swirl-demo-app-upload-limit`
and the `/health/*` path rewrite, so Traefik answers a throttled request with
`429` before it buffers the body or reaches a health check, which reads the
database.

Traefik keeps a separate bucket for each Ingress path (`/api/users`,
`/api/orders`, the three documentation paths, `/`, and each `/health/*` route),
so a visitor gets `average` requests per second, with bursts of up to `burst`
requests, on every path. A request beyond the burst waits at most half the
interval between two requests at the average rate, and is refused otherwise.
Size `burst` to cover the requests one page load sends together on `/`, since a
high `average` with a small `burst` still refuses page loads. Traefik also
forgets a visitor after about 2 idle seconds and then starts a full bucket, so
`burst` can be at most twice `average`; a page load that needs a larger burst
needs a higher `average`.

Traefik picks the bucket from the last `X-Forwarded-For` entry it receives, and
groups IPv6 visitors by `/64`. The platform Traefik keeps that header only from
the peers it trusts: the Cloudflare edge in direct mode, or the Tunnel on
loopback in HA mode. Cloudflare appends the address that connected to it, so the
last entry is the visitor. A request from any other peer arrives with the header
stripped, and all such requests share one bucket. The setting therefore needs a
platform that receives its public traffic through Cloudflare. A direct-mode
install that skipped Cloudflare, as `SERVER_EXPOSURE=local` does by default,
would put every visitor in one bucket and the renderer cannot tell, so leave the
setting off there. A remote cluster's Traefik trusts no forwarding proxy, so the
renderer refuses the setting for remote environments.

Throttled responses come from Traefik, not the application. They carry
`Retry-After` and `X-Retry-In` but no `RateLimit-*` headers or `X-Request-Id`,
and `swirl_rate_limit_rejections_total` does not count them.

Limitations:

- each Traefik pod counts on its own; the platform's HA mode runs one Traefik
  per control-plane node, so a visitor can reach the node count times the
  setting, whatever this application's `highAvailability` setting is
- Traefik keeps the counters in memory and starts them afresh on restart and on
  every routing change in the cluster, such as any rollout or scaling event, so
  treat the limit as approximate
- it is a per-visitor ceiling, not a volumetric DDoS defense; that stays with
  Cloudflare

### Bot Protection

The template ships no bot challenge. The platform's admission policy rejects
`forwardAuth`, `errors`, and plugin Middlewares in application namespaces, so a
challenge cannot run in Traefik. Add one on the Cloudflare zone, scoped to this
application's host. Basic Bot Fight Mode does not fit: it covers the whole zone
and cannot be skipped by WAF rules, and the platform's Cloudflare setup turns it
off because it challenges Docker Registry clients. Use a WAF custom rule with a
Managed Challenge action instead, or Super Bot Fight Mode with a skip rule.

Challenge page loads only. API clients and uptime checks cannot solve a
challenge, and neither can the SPA's own requests for lazily loaded scripts and
`/runtime-config.json` once the visitor's clearance expires. For example,
challenge this expression, whose extensions match the static files NGINX
serves without falling back to the app shell:

```text
http.host eq "demo.example.com"
and not starts_with(http.request.uri.path, "/api/")
and not starts_with(http.request.uri.path, "/health/")
and not http.request.uri.path.extension in {"css" "js" "json" "ico" "png" "svg" "woff" "woff2"}
```

The platform's Cloudflare reconcile updates only the rules it names, so a rule
added for the application is kept.

## HTTPS And Browser Headers

Traefik Ingress:

- terminates TLS for the configured application hostname (the platform's Cloudflare/edge configuration handles HTTP-to-HTTPS redirection; no in-cluster `redirectScheme` middleware is installed yet)
- forwards scheme/host information

Spring uses the framework forwarded-header strategy so secure-request handling and default security headers see the proxied HTTPS scheme.

NGINX serving the SPA adds:

- `Strict-Transport-Security: max-age=31536000; includeSubDomains` when `X-Forwarded-Proto` is `https`
- `X-Content-Type-Options: nosniff`
- `Referrer-Policy: strict-origin-when-cross-origin`
- `X-Frame-Options: DENY`
- hidden NGINX version tokens

The backend relaxes frame options to same-origin only when security is disabled for local H2 console use. Production keeps the security default.

A project-specific Content Security Policy and Permissions Policy are not configured yet and should be added/tested before using third-party scripts or sensitive browser capabilities.

## Data Privacy

Potential personal data:

- display name
- username
- email
- created/modified principal identifiers
- structured logs and browser-test artifacts

Current minimization:

- no passwords in application systems
- DTOs exclude audit principals/version
- no request-body logging
- generic unexpected-error responses
- list limits reduce accidental bulk exposure
- production APIs require authentication

Not implemented:

- purpose/consent records
- retention and scheduled purge
- user export
- deletion/anonymization
- field-level encryption
- data classification labels

Email is displayed by the demo and cannot be irreversibly hashed. Platform volume/backup encryption should protect data at rest; application-level envelope encryption with managed KMS is appropriate when the threat model requires field confidentiality from database operators or backups.

Entity auditing (timestamps and principals on each row) records only the latest change. The [audit trail](#audit-trail) records every change and every rejected request.

## Kafka And Event Security

Consumers validate required identifiers, allowed statuses, persisted identity, and state transitions. Results superseded by an order edit or deletion are ignored; other invalid events fail rather than mutating the wrong order.

Reliability controls such as idempotent production, retries, and DLT are not security controls by themselves.

Environment responsibilities:

- broker authentication/authorization
- transport encryption
- topic ACLs
- credential rotation
- retention and quota policy
- network isolation

The local Kafka demo is plaintext and unauthenticated. Do not expose port `29092` publicly.

Events currently contain order/user/product IDs and resolved user name. Avoid adding email, tokens, credentials, or unnecessary personal data to events. DLT retention can extend the life of a failed payload and must be included in privacy policy.

## Caching Security

Redis stores serialized user and order objects in production cache regions for ten minutes.

Requirements for real deployments:

- keep Redis network-private
- authenticate/encrypt transport when platform capabilities support it
- avoid caching credentials/tokens
- review personal-data exposure in cache and backups
- use isolated key prefixes/databases when sharing Redis
- ensure eviction after security-sensitive updates

The cache is not an authorization decision store.

## Secrets And Supply Chain

Deployed secret flow:

- PostgreSQL and GitLab credentials originate in Vault
- External Secrets creates namespace-scoped Kubernetes Secrets
- image pull credentials are mounted only where required
- GitLab CI injects Maven/npm/registry/Git configuration through Secrets
- Git credential prompting uses a temporary askpass file removed after push

Container hardening:

- digest-pinned CI and base images
- runtime images contain verified artifacts only in GitLab CI
- fixed non-root users
- dropped capabilities
- read-only root filesystem in Kubernetes
- no application service-account token

Still required for a stronger supply-chain posture:

- image SBOMs published and signed with each release (a source SBOM is already generated by `03-security`)
- image signing/verification and provenance
- SAST/DAST
- admission policy checks
- base-image vulnerability policy

SonarQube analysis runs automatically in `02-quality` on the default branch in both standard and full mode, independently of optional manual `01-e2e`. The scanner imports JaCoCo and LCOV coverage, submits without waiting for the quality gate, and authenticates with a masked project-scoped token. The reporting job retains dependency-audit output and is allowed to fail, so findings never block `01-release`. Compilation and package validation remain required; unit tests and the 85 percent coverage policy are visible, non-blocking jobs.

Application scans use a protected, masked project analysis token; administrator
credentials stay with provisioning automation. Platform discovery provisions
tokens and requests stale analyses for platform-local workloads; see
[discovery scope](code-quality.md#how-it-runs) and the
[code-quality template contract](code-quality.md#adapting-the-template)
before changing authentication, source scope or CI job rules.

`03-security` uses a digest-pinned Trivy image to scan dependency manifests, infrastructure-as-code, and the repository working tree for vulnerable packages, misconfigurations, and exposed secrets. It also writes a CycloneDX SBOM of every Maven and npm dependency, including build-time ones (`security-reports/sbom.cdx.json`, published as the pipeline's CycloneDX report). It retains the JSON, SARIF and SBOM reports for seven days and exits nonzero for high/critical findings, while `allow_failure` keeps the signal optional. The job is numbered after quality but has no dependency on it: it is manually runnable in standard mode and runs automatically in full mode.

## Deployment Environment Isolation

Environments can share a cluster while retaining distinct namespaces. The
platform owns local namespace network policies and quotas; application delivery
cannot replace or bypass them with its own NetworkPolicy. Each generated
ExternalSecret uses the registered environment's scoped Vault store. Shared
cluster environments still share the Kubernetes control plane, nodes and maintenance
boundary; use remote clusters when that separation is required.

All deployment targets use the same central PostgreSQL, Redis, Kafka and Keycloak
services. Each has a separate logical database/login, Redis ACL user/key prefix,
and Kafka SCRAM principal/topic/group prefix. Target Vault policies expose only
the selected environment's application credentials and shared registry credential.
Applications never receive platform administrator credentials: the database setup
Job creates the environment's database and role with that environment's
provisioning login, which can manage only the roles it created or was given, and
the services never receive that login.

The shared realm has a separate `swirl-demo-app-<env>-web` client for each environment.
Both APIs validate issuer, signature and the matching audience, so a token issued
for integration cannot authorize production requests. Local Compose retains its
disposable realm and `swirlapp-web` audience. See
[production identity](deployment.md#production-identity) and
[shared service configuration](deployment.md#kubernetes-desired-state).

## Actuator And Observability

Actuator health and metrics are unauthenticated at the Spring filter level for probes/scraping. The external boundary is Kubernetes networking:

- public ingress maps only `/health/user` and `/health/order` to the health summary
- metrics and other Actuator routes use ClusterIP services
- `/actuator/deadletters` additionally needs a bearer token, and the `APP_SECURITY_ROLES_OPERATOR` realm role when set, because it can replay records; it never returns payloads
- NetworkPolicy restricts traffic to the declared application and ingress paths
- an egress NetworkPolicy limits application pods to their datastores, DNS, the identity provider and public HTTPS; `check-manifest-policy.py` fails any target that ships NetworkPolicies without an egress policy covering every workload

### Log redaction policy

Deployed profiles (`uat`, `prod`) write structured JSON with the message, its arguments, the MDC and stack traces. Application code may log:

- generated identifiers: request ID, user ID, order ID, product ID, Kafka partition and offset
- states, counts, durations, SQL states, and exception types

It must not log:

- tokens, authorization codes, `Authorization` headers, cookies, passwords, or client secrets
- personal data such as names, usernames, and email addresses; log the user ID instead
- request or response bodies
- database or driver error messages, which quote the rejected values; log the SQL state instead

Stack traces are kept for unexpected failures (`Unhandled request failure`) because diagnosis needs them, so log access must stay restricted to operators. The `dev` and `test` profiles log Spring MVC at DEBUG, which prints request bodies; never enable them against real data.

`GlobalExceptionHandlerLoggingTest` and `NotificationServiceTest` capture log output and fail if a rejected value or personal data reaches it. Add a test of the same kind with any new log statement that touches user input.

### Audit trail

Three records answer different questions, and none replaces another:

| Record | Answers | Where |
| --- | --- | --- |
| Entity auditing | who created and last changed this row, and when | `created_by`, `created_date`, `last_modified_by`, and `last_modified_date` columns |
| Application audit trail | who changed what, and which requests were refused | `dev.swirlit.demo.audit` logger |
| Platform logs | what the service was doing (diagnostics) | every other logger, plus ingress and Kubernetes logs |

`AuditTrail` (in `swirlapp-common`) writes one entry per user or order creation, update, and deletion after its transaction commits, per rejected bearer token (`authentication.failed`), and per request refused by authorization (`authorization.denied`). In JSON logs each entry carries `audit.action`, `audit.resource_type`, `audit.resource_id`, `audit.actor` (the token subject, `anonymous`, or `system`), `audit.outcome`, and the `requestId`. Entries follow the redaction policy above: no tokens, names, usernames, email addresses, or request bodies.

Log lines are not immutable. Route the audit logger to its own index or stream with restricted write access and a retention period set by your compliance needs; `SecurityAuditTest` and `AuditTrailTest` pin what is recorded.

The custom database health indicator validates JDBC connectivity (`Connection.isValid(2)`) without exposing record counts or raw exception messages. Spring uses `show-details: when-authorized`; review operational role configuration (`management.endpoint.health.roles`) before exposing health details beyond trusted cluster callers.

## Security Testing

Current tests verify:

- anonymous API request receives `401`
- JWT-authenticated request reaches a secured controller
- body/path/query validation failures
- malformed JSON handling
- response DTOs omit private entity fields
- safe/unsafe request-ID behavior
- rate-limit enforcement
- Kafka identity/status/state validation
- transient failures are retried rather than misclassified
- duplicate event outcome is idempotent
- frontend guard/interceptor/auth initialization
- real Authorization Code + PKCE browser login

`UserAuthorizationMatrixTest` covers anonymous, forged-token, authenticated, wrong-role, and permitted callers over real HTTP. Threat-focused tests should add CORS, security headers, token edge cases, redaction, and edge/global throttling.

## Security Review Checklist

Before merging a sensitive change:

- Is authorization enforced by the backend, not just the UI?
- Are public paths intentionally public in both Spring Security and ingress?
- Does every new request field have validation and a size bound?
- Does the response DTO expose only supported fields?
- Could logs, Problem Details, metrics, events, DLTs, caches, or test artifacts reveal secrets/personal data?
- Are new credentials sourced outside Git and scoped minimally?
- Does the change alter issuer, redirect URI, CORS, or proxy trust?
- Is retry behavior safe and bounded?
- Is message processing idempotent under duplicates/restarts?
- Are migrations backward compatible with rollback?
- Do tests cover anonymous, invalid, failure, and replay paths?
- Are operational detection and recovery documented?

## Related Guides

- [Features](./features.md)
- [Data Model](./data-model.md)
- [Deployment](./deployment.md)
- [Operations](./operations.md)
- [Testing](./testing.md)
- [Architecture and ADRs](./architecture.md)
- [Threat Model](./threat-model.md)

### Runtime dependency maintenance

Spring Boot 4.1.2 supplies patched Tomcat, Netty, Log4j and PostgreSQL JDBC
dependencies. The parent POM additionally pins Jackson 2.21.8 and 3.1.8
(`jackson-2-bom.version`, `jackson-bom.version`) for CVE-2026-110879, and
Kafka's transitive `at.yawk.lz4:lz4-java` to 1.12.1 for CVE-2026-59949,
CVE-2026-106451 and GHSA-48mj-8f7c-7qfm. Remove these overrides
when the managed dependency versions include the fixes. Runtime Dockerfiles
apply Alpine security updates before dropping privileges. Both web Dockerfiles
also update the packages inherited from the pinned unprivileged NGINX image
and restore UID/GID 101 for runtime. Rebuild and scan
the resulting images when updating these dependencies; a repository scan alone
does not check the operating-system packages in a deployed image.

### Container configuration hardening

The application workloads run with UID and GID 10001, above the host system-user
range, with the existing read-only filesystem, dropped capabilities and runtime
seccomp profile. Writable application data and temporary files use explicit
volumes. `infra/scripts/check-manifest-policy.py` fails the build when a rendered
workload loses any of these settings; see the
[testing guide](testing.md#kubernetes-and-delivery-verification).
