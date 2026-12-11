# Technical Roadmap

Swirl Demo App is a reusable application template, not a product roadmap. New work should demonstrate a technical capability that can be transplanted into another service with little domain knowledge. User and order behavior should remain the smallest useful example needed to prove the pattern.

## Contribution Rules For Roadmap Work

- Prefer infrastructure, architecture, security, operability, testing, and developer-experience capabilities over business features.
- Add product behavior only when a technical pattern needs an end-to-end example.
- Keep optional infrastructure behind profiles, properties, or overlays so the default developer loop stays lightweight.
- Every added pattern needs tests, configuration documentation, operational notes, and a clear removal path.
- Do not add distributed-systems patterns merely to name them. Add them when the example can demonstrate the failure mode they solve.

## Bugs to fix

Bugs, failing checks, security findings, and code smells found while working on another task. Each entry names the file or area, what is wrong, and how to reproduce it.

- [ ] Threat model C1: both services' `application.yml` set `spring.profiles.default: dev`, where security and `@PreAuthorize` are off, the H2 console is on and Spring MVC logs request bodies, and `Dockerfile.runtime` names no profile, so a Deployment that loses `SPRING_PROFILES_ACTIVE=prod` serves every API without a token; `check-manifest-policy.py` does not require the variable. Reproduce: run the `swirlapp-user` image without `SPRING_PROFILES_ACTIVE` and call `GET /api/users` with no token.
- [ ] Threat model C2: `RateLimitFilter` (order `LOWEST_PRECEDENCE - 10`) runs after Spring Security's chain (order -100), so requests without a valid token are refused before they are counted and the visitor-IP bucket that `docs/security.md#rate-limiting` describes is never reached in deployed profiles. Reproduce: with security on (the `prod` profile or `app.security.enabled=true`), `app.rate-limit.enabled=true` and a limit of 1, three anonymous requests to `/api/users` get three 401s and no 429.
- [ ] Threat model C6 (remaining): `management.endpoint.health.roles` is unset, so `show-details: when-authorized` exposes health details on the public `/health/user` and `/health/order` routes to any caller with a token the API accepts, which any shared-realm user gets by signing in through the environment's web client. (`DatabaseHealthIndicator` now uses `connection.isValid(2)` without table counts or raw exception messages.) Reproduce: `curl -H "Authorization: Bearer <token from the environment's web client>" https://<host>/health/user` returns full component details.
- [ ] Threat model C17: `RequestIdFilter` keeps a valid caller-supplied `X-Request-Id` as the only request ID, so a caller can file its audit lines under an ID copied from someone else's request. Reproduce: send `X-Request-Id: copied-id` with a write and read the `requestId` of its audit line. Keep a server-generated ID and log the caller's value as a separate field.
- [ ] Threat model C19 and E8: the audit trail misses reads and Kafka-driven changes. `GET /api/users`, `/api/users/{id}`, `/api/orders` and dead-letter listings write no entry, and `OrderResultListener` moves an order to APPROVED or REJECTED with no `AuditTrail` entry, `last_modified_by='system'`, and nothing naming the topic, offset or event ID. Reproduce: follow [Try The Flow](README.md#try-the-flow) and grep the order service log for an audit line about the approval; there is none.
- [ ] Threat model C22 (remaining): entity versions are not exposed (`ETag` / `If-Match`), so a client cannot tell that its `PUT` overwrote a newer change. (`GlobalExceptionHandler` now maps `OptimisticLockingFailureException` to `409 Conflict`.) Reproduce: send two sequential `PUT` requests against the same user or order without a version precondition.
- [ ] Threat model K1, K2 and K3: `JWT_AUDIENCE` falls back to `swirlapp-web` in both `application.yml` files instead of failing in `uat`/`prod`; `infra/k8s/backend-runtime.properties` and the `infra/onboarding.json` rewrite fetch the JWK set from `http://keycloak.<zone>:8080`, and nothing refuses a non-HTTPS `jwk-set-uri` in `uat`/`prod`; and only `EnvironmentJwtTest` (user service, audience only) runs a real decoder, so no test pins the rejection of a wrong issuer, an expired token, `alg=none` or HS256, or an unknown key, and the order service has no audience test. Reproduce: `grep -n "JWT_AUDIENCE:\|JWT_JWK_SET_URI=http:" swirlapp-*/src/main/resources/application.yml infra/k8s/backend-runtime.properties infra/onboarding.json`.
- [ ] Threat model K6, K7 and K9: `infra/keycloak/production-client.json` accepts the wildcard redirect `https://demo.swirlit.dev/*` (asserted by `test-onboarding.py`) instead of the exact `https://<host>/`, attaches a client-level `groups` mapper that puts every platform group into ID and access tokens whatever scope was asked, and records no token lifetimes, refresh-token rotation or session limits; `configure-keycloak.py` keeps an existing `offline_access` optional scope (asserted by `test-keycloak.py`). Reproduce: read `redirectUris` and `protocolMappers` in the file.
- [ ] Threat model W5 (remaining): nothing under `infra/` adds a Traefik `redirectScheme` middleware to redirect HTTP to HTTPS inside the cluster. (`swirlapp-web/nginx.conf` now emits `Strict-Transport-Security` when `X-Forwarded-Proto` is `https`.) Reproduce: `grep -rn -i "redirectScheme" infra` finds nothing.
- [ ] Threat model E2 (remaining): `OrderResultListener` matches a result to its order only by order, user and product while PENDING, never to the request correlation ID it answers. A late, redelivered or replayed result can still apply after an edit from user A to B and back. (`order_inbox` is now written only when a state transition actually applies.) Reproduce in `OrderResultListenerTest`: create an order for user 1, edit it to user 2 and back, then deliver the first request's result.
- [ ] Threat model D1: `.github/workflows/sync-gitlab.yml` runs on a push to any branch with `REPOSITORY_SYNC_ADMIN_TOKEN` and `GITLAB_SYNC_TOKEN` as job-level env, and any workflow a writer pushes can read repository secrets; the GitLab token is Maintainer with `self_rotate` (`configure-repository-sync.sh`) and job-token push is on (`configure-code-quality.sh`), so every pipeline the bot starts can push protected `main` and `v*` tags. Reproduce: read the `on: push` trigger and `access_level` in `configure-repository-sync.sh`.
- [ ] Threat model D4: `uat_release()` in `ci-release.sh` takes the release from `git log -1 --grep='^deploy: pin uat to'` over all history reachable from main and trusts that commit's trailers, without `--first-parent`, a check that CI wrote it, or a comparison with the digests uat actually runs, and `v*` tags are unprotected (`configure-code-quality.sh` protects only the default branch), so a merged commit with that subject can promote any finalized release to prod. Reproduce in `test-promotion.py`: merge a later-dated commit with that subject naming an older release.
- [ ] Threat model D5 (remaining): the prod deploy renders the current `main` tip rather than `uat`'s tested revision, so infrastructure merged after `uat`'s deployment reaches `prod` without a `uat` run; and `check-manifest-policy.py` accepts an image from any registry. (`02-deploy` now runs `check-manifest-policy.py` on the rendered environment before committing or applying.) Reproduce: inspect `deploy_release` in `infra/scripts/ci-release.sh` and the image check in `infra/scripts/check-manifest-policy.py`.
- [ ] Threat model D6 (remaining): `01-build` still runs on the `int` runner that also runs branch jobs, and `01-release` checks `test -s "$KANIKO_EXECUTOR"` without verifying a pinned digest. (Release builds now disable Kaniko layer caching and use a dedicated `swirl-demo-app-kaniko-executor-release-v1` executor cache key separate from snapshot/branch jobs.) Reproduce: inspect `01-build` and `01-release` in `.gitlab-ci.yml`.
- [ ] Threat model D10 (remaining): CI runs `npm ci` with lifecycle scripts enabled (`ci-verify.sh` and the `01-e2e` job), fetches a tool outside the lockfile (`npx --yes markdownlint-cli2@0.23.3`), and installs unpinned `apk` and `apt-get` packages. (`dependabot/*` branches now skip `01-snapshot` and `02-deploy`.) Reproduce: `grep -n "npm ci\|npx --yes\|apk add\|apt-get install" infra/scripts/ci-verify.sh .gitlab-ci.yml`.
- [ ] Threat model D19 (remaining): onboarding leaves job artifacts of the public project readable (Trivy reports, test reports, deployment receipts) and makes the Sonar project public. (`configure-code-quality.sh` now creates `SONAR_TOKEN` with `protected: true`.) Reproduce: inspect `project-settings.json` and `update_visibility` in `infra/scripts/configure-code-quality.sh`.

## Needs Input

Parts of tasks that cannot advance without the owner's decision or information. Only the part needing input is set aside here; the rest of the task keeps moving. Answer under the item, and the next agent run applies the answer and removes the entry.

- [ ] **SECURITY.md channel and supported releases:** Which private channel should `SECURITY.md` give for vulnerability reports, and which releases does it support? Channel: (a) GitHub private vulnerability reporting on the public mirror (needs enabling in repository settings); (b) a security e-mail address you name; (c) GitLab confidential issues on `gitlab.swirlit.dev`. Releases: (1) only the latest minor release; (2) the latest two. The rest of the policy can be written without this. *(task: Product Direction › Identity And Positioning › SECURITY.md; asked by: Coding Agent)*
  - Answer:
- [ ] **Argo CD ComparisonError source:** Where does the Argo CD `ComparisonError: Object 'Kind' is missing` come from now? Every pinned `int`/`uat`/`prod` revision has a `kustomization.yaml`, so Argo CD should build with Kustomize and never parse `settings.json`, and all three environments render cleanly with `kustomize build` (every object has a `kind`). Please paste the current Application condition message (`kubectl -n infra get application swirl-demo-app-int -o jsonpath='{.status.conditions}'`) or say whether the platform forces the directory source type. *(task: Kubernetes And Delivery › Argo CD ComparisonError; asked by: Coding Agent)*
  - Answer:
- [ ] **Canary overlay adoption:** Should an environment use the canary overlay (`infra/overlays/canary`)? It needs the Argo Rollouts controller and CRDs, which `swirl-cloud` does not install. Options: (a) keep it as an example only; (b) install Argo Rollouts in `swirl-cloud` and add a `canary` setting to `settings.json` so `render-deployment.py` can select the overlay per environment, starting with `int`. *(task: Kubernetes And Delivery › Canary deployment; asked by: Infra Agent)*
  - Answer:
- [ ] **Threat model platform controls:** Which remaining platform controls should `swirl-cloud` provide for the open rows of the [threat model](docs/threat-model.md), and which should the template record as accepted risk? (`swirl-cloud` already implements Redis ACLs, `ClusterSecretStore` namespace conditions, `apps-int` Pod Security enforcement, and Keycloak brute-force/password policy; `swirl-demo-app` now creates per-environment DB roles via `swirl-demo-app-db-setup`.) Still open on the platform side: TLS to PostgreSQL, Kafka (`SASL_SSL`), and Redis (C23, E6, R3); per-service (vs per-environment) DB roles and Kafka principals with per-topic ACLs (C24, E1, E7); a dedicated prod namespace or admission rules for its labels and Secrets (D11, D12); TLS for the internal registry, GitLab API, Sonar, and Vault (D18); protected release/uat/prod runners and Argo CD Application admission (D3); Keycloak MFA/event settings and a realm-scoped provisioning account (K8, K10, K11); and an app-scoped Vault token for onboarding (D21). Options: (a) add them to `swirl-cloud`, and the next run wires each one in here as it lands; (b) accept them, and the model marks those rows Accepted with your decision; (c) decide per item. *(task: Compliance Evidence › Threat model; asked by: Coding Agent)*
  - Answer:

## Priority: Delivery And Data Correctness

- [x] Replace the order database/Kafka dual write with a transactional outbox and a small relay implementation; provide polling and CDC variants as documented alternatives.
- [x] Add an inbox or processed-event store so consumer idempotency survives restarts and duplicate events can be measured.
- [x] Add DLT inspection, replay, quarantine, and retention tooling with an operator-safe runbook.
- [x] Define event schema compatibility rules and demonstrate versioned events with backward-compatible consumers.
- [ ] Add Testcontainers integration tests for PostgreSQL, Redis, and Kafka, including migration, retry, DLT, duplicate-delivery, and restart scenarios.
- [ ] Demonstrate saga orchestration or choreography only after adding a second compensating write; keep the example domain minimal.

## Priority: Security And API Governance

- [x] Add reusable role/authority mapping from Keycloak claims and method-level authorization examples with `@PreAuthorize`.
- [x] Add an authorization test matrix covering anonymous, authenticated, wrong-role, and permitted callers.
- [x] Move OpenAPI access behind a production switch or operator authorization while leaving it convenient in development.
- [ ] Turn public API documentation off in `uat` and `prod` (`"apiDocs": false` in `infra/environments/uat/settings.json` and `infra/environments/prod/settings.json`). Both environments now run `1.15.17`, which supports the `apiDocs` switch, so this is ready to flip.
- [ ] Add a distributed rate-limit implementation at the gateway or Redis layer; retain the in-process filter as the single-instance reference.
- [ ] Add API versioning and compatibility policy, generated frontend clients, and contract-drift checks in CI.
- [x] Add an optional HATEOAS affordance example and explain when Richardson level 3 is worth the client coupling; keep OpenAPI documentation distinct from hypermedia controls.
- [ ] Add consumer-driven contract tests for service and event contracts.
- [ ] Add a small field-encryption example backed by envelope encryption/KMS abstractions (can use `swirl-cloud`'s version-2 `"fieldEncryption"` Vault transit contract); document key rotation and keep passwords in Keycloak.
- [ ] Add SBOM generation, image signing and verification, secret scanning, SAST, dependency scanning, and a baseline DAST stage. Done so far: `03-security` scans dependencies, IaC and secrets with Trivy and publishes a CycloneDX source SBOM. Remaining: image SBOMs and signatures at release with verification before deployment, SAST, and baseline DAST.
- [x] Resolve the findings of the CI `03-security` job (2026-10-04, pipeline 723): one critical prototype-pollution issue in a build-time worker-pool dependency and high denial-of-service issues in the router and HTTP-client dependencies; the job is report-only, so they do not block delivery. Fixed 2026-10-14 by moving Angular to 22.2.2 with a refreshed lockfile (piscina, router, undici, fast-uri, proxy-addr) and pinning Jackson 2.21.7/3.1.7 and lz4-java 1.11.4; a local `trivy fs` reports no HIGH or CRITICAL findings.
- [x] Give the order, user and web deployments an explicit non-root pod and container `securityContext` (Trivy KSV-0118 reports the default context, which allows root). The base Deployments already set it; the finding came from the HA overlay's standalone partial Deployments, now inline patches in `infra/overlays/ha/kustomization.yaml` with an identical rendered output.
- [ ] Define retention, export, anonymization, and deletion examples for personal data without expanding the demo into an account-management product (can wire `swirl-cloud`'s version-2 `"anonymize"` SQL hook for test-data refresh).
- [x] Add request-size limits: the services answer bodies over 64 KB with `413` (chunked bodies once they pass the limit) and chunked form or multipart bodies with `411`, behind the ingress's 10 MB limit.
- [x] Add edge security examples for global throttling and optional bot protection (Traefik `rateLimit` middleware chained after `swirl-demo-app-upload-limit`, opt-in per environment setting, since the client IP Traefik sees depends on the platform's load balancer). The `edgeRateLimit` setting chains `swirl-demo-app-rate-limit` ahead of the upload limit, not after it, so a throttled request is refused before Traefik buffers its body, and ahead of the database-reading health routes; burst is capped at twice the average because Traefik restarts an idle visitor's bucket full, and remote environments are refused because their Traefik trusts no forwarding proxy. Bot protection is documented as a Cloudflare zone setting, since the platform forbids plugin and `forwardAuth` Middlewares.

## Priority: Resilience And Asynchronous Work

- [ ] Add a deliberately small outbound HTTP adapter so timeout, retry with jitter, circuit breaker, bulkhead, and fallback behavior can be demonstrated and tested realistically.
- [ ] Provide a bounded `@Async` executor example with context propagation, backpressure, shutdown behavior, and a job-status resource; do not use unbounded fire-and-forget work.
- [x] Add a scheduled maintenance example for records with explicit retention semantics, leader election, idempotency, and dry-run support.
- [x] Define cache behavior for Redis outages, stampede prevention, eviction/versioning, and stale-data tradeoffs.
- [x] Add graceful Kafka degradation and readiness semantics that distinguish optional messaging from a required dependency.
- [ ] Add a dynamic feature-flag SPI with local configuration and an optional OpenFeature/FF4J provider, safe defaults, targeting tests, change auditing, and a clear distinction from user entitlements.
- [ ] Add fault-injection and recovery tests for database, Kafka, Redis, and identity-provider outages.

## Priority: Observability And Operations

- [x] Add OpenTelemetry traces and propagate trace context across HTTP and Kafka alongside the existing request ID.
- [ ] Export spans from deployed environments to `swirl-cloud`'s APM gateway (`http://apm-gateway.infra.svc.cluster.local:4318`): declare `"observability": {"tracing": true}` in `infra/onboarding.json` (with `traceSampleRate` overrides if needed), mount the Vault `apps/swirl-demo-app/<env>/observability` ExternalSecret into `swirlapp-user` and `swirlapp-order`, and allow egress to `infra` pods labelled `app: apm-gateway` on port `4318` in `infra/k8s/network-policy.yaml`.
- [x] Add reusable Micrometer business/event metrics for publish latency, consumer lag, retries, DLT records, cache behavior, and rate-limit rejections.
- [x] Define service-level indicators, objectives, Prometheus alerts, and Grafana alert views for availability, latency, errors, saturation, and event backlog.
- [x] Add log redaction tests and a documented policy for tokens, personal data, request bodies, and exception details.
- [ ] Load `infra/observability/slo-rules.yaml` into `swirl-cloud`'s Prometheus through the platform's onboarding contract: declare `"alerts"` in `infra/onboarding.json` so onboarding validates the rules with `promtool` and publishes `application-alerts-swirl-demo-app` (`swirl-cloud.io/prometheus-rules=true` in `infra`) for Prometheus's `rules-sidecar`, and retire the unread per-namespace `prometheus_rule: "1"` ConfigMap.
- [ ] Add optional log/metric anomaly detection only after stable baselines and actionable alert ownership are defined.
- [x] Add audit events for security-sensitive actions and document separation between entity auditing, application audit trails, and platform logs.
- [ ] Add backup/restore drills for PostgreSQL and persistent Kafka/Redis data, with recovery-point and recovery-time targets.
- [ ] Add load, soak, and capacity baselines with reproducible k6 or Gatling scenarios.

## Priority: Kubernetes And Delivery

- [ ] Add environment-specific Kustomize overlays or a Helm chart for names, domains, registry, replicas, and resource sizing.
- [ ] Add an optional API-gateway profile for centralized routing, authentication policy, quotas, contract publication, and edge observability without replacing service-side controls.
- [x] Add HorizontalPodAutoscaler, PodDisruptionBudget, topology spread, and rolling/canary deployment examples. The HA overlay carries the autoscalers, disruption budgets, topology spread and rolling-update settings; canary delivery is split out below.
- [x] Add a canary deployment example (for example Argo Rollouts with an analysis step on error rate), kept optional like the HA overlay. `infra/overlays/canary` wraps the Deployments in Rollouts with a Prometheus error-rate analysis; it is rendered and policy-checked in CI, and enabling it waits in Needs Input.
- [x] Add explicit egress NetworkPolicies for PostgreSQL, Redis, Kafka, Keycloak, DNS, and approved external endpoints. `allow-swirl-demo-app-egress` ships with the base and prod (dedicated `int`/`uat` namespaces keep the platform's policies), and the manifest policy check rejects a target whose workloads lack an egress policy. Prod picks it up with its next release.
- [ ] Add optional service-mesh documentation only when mTLS, traffic policy, or service-to-service telemetry is demonstrated.
- [ ] Add ephemeral preview environments and automated teardown for pull requests.
- [x] Add policy-as-code checks for Kubernetes manifests and container security contexts.
- [ ] Add release promotion, rollback, provenance, and environment-approval examples without weakening Argo CD ownership. Done so far: no-rebuild `uat` → `prod` promotion from the GitLab UI, API, and `mask promote prod` (`infra/scripts/promote-prod.sh`). Remaining: rollback workflow, provenance attestation, and an environment-approval gate.
- [ ] *(waiting in Needs Input)* Fix the `swirl-demo-app-int`/`-uat`/`-prod` Argo CD `ComparisonError: Object 'Kind' is missing`: the Application source directory also contains `infra/environments/<env>/settings.json`, which Argo CD parses as a manifest. Exclude it (`directory.exclude`) or move the settings outside the source path.

## Priority: Testing And Quality

- [x] Add ArchUnit rules for shared-module and service boundaries.
- [x] Add mutation testing for service and event-state logic.
- [x] Add REST-assured or full-context HTTP integration tests against packaged applications.
- [x] Add accessibility testing for the Angular critical path and automated checks for keyboard navigation and semantic labels.
- [x] Add visual regression tests for the deliberately small UI surface. `e2e/visual.spec.ts` compares the login, user, and order screens in Chromium, Firefox, and WebKit against baselines made in the pinned Playwright image, and the optional E2E job runs it.
- [ ] Extend the existing automatic Sonar reporting with Java 25-specific analyzer validation, OWASP Dependency-Check, and opt-in enforcement of quality gates.
- [x] Add Markdown linting and internal-link validation for `README.md`, `TODO.md`, and `docs/`.

## Priority: Template Experience

- [ ] Make the dev container application-only and point each development environment at shared infrastructure namespaces; retain local infrastructure as an explicit opt-in profile.
- [ ] Add a template initialization script for group ID, package, service names, image registry, domains, namespaces, and identity-provider settings. [ADR 0015](docs/adr/0015-template-distribution.md) makes this the Copier questionnaire.
- [ ] Separate example-domain modules from reusable starters so adopters can remove users/orders without untangling infrastructure code.
- [ ] Package request IDs, Problem Details, rate limiting, auditing, Kafka reliability, security defaults, and test fixtures as optional internal starters.
- [ ] Add a third minimal reference service only if it proves a missing pattern such as synchronous resilience, saga compensation, or gRPC.
- [x] Add Renovate or Dependabot with grouped, verified platform upgrades.
- [ ] Add a documented compatibility matrix and automated upgrade tests for supported Java, Node, browser, database, Kafka, and Kubernetes versions.

## Product Direction (added 2026-10-05)

The product is the template itself; the user and order domain stays the smallest example that proves each pattern, as the rules above require. Generators such as Spring Initializr produce a project once and leave it, and JHipster's upgrade only regenerates applications built on its own generator; neither gives evidence that the result passes a security review, and projects drift from the template as soon as it improves. The niche to own is **the audited service starter for regulated enterprise teams**: Java and Angular teams in banking, insurance, energy and the public sector who must pass security, architecture and supplier reviews (DORA, NIS2, ISO/IEC 27001) before anything reaches production. [ADR 0014](docs/adr/0014-template-scope-and-audience.md) records this scope, the audience and the non-goals.

Differentiators:

1. A service generated with only the capabilities it needs, which keeps receiving template improvements as reviewable merge requests.
2. Compliance evidence shipped with every release: OWASP ASVS mapping, threat model, SBOM, signatures and scan results in one pack.
3. Every distributed-systems pattern demonstrated by its failure mode, with tests, runbooks and a removal path.
4. A measured production-readiness score for any project generated from the template.

### Identity And Positioning

These items make what the template is (a reusable service starter whose user and order flow is only the smallest example), what it does, and what it aims at (the audited starter above) read the same wherever someone meets it, without presenting roadmap work as shipped.

- [x] **ADR — scope and audience:** add `docs/adr/0014-template-scope-and-audience.md` recording this Product Direction as the template's identity: the product is the template and the user/order flow only its smallest example; the audience is Java and Angular teams in regulated sectors facing security, architecture and supplier reviews; new work follows the Contribution Rules above; the non-goals are a growing business domain, one-shot generated copies, certifying anyone as compliant, and a mesh, saga or gateway before an example needs one; and nothing is called audited, evidenced or compliant before its evidence ships. List it in `docs/architecture.md`, link it from the Product Direction paragraph, and amend ADR 0002, whose "login and create/list flows only" no longer matches the SPA's edit and delete views.
- [x] Add a **Before You Adopt** section ahead of **Adapting The Template** in `docs/code-quality.md`, linked from `README.md` and `docs/development.md`, listing what a team accepts today, each with its source: GPL 3.0 for distributed services (ADR 0013), the `swirl-cloud` onboarding contract for cluster delivery (Compose runs anywhere), a user/order example that cannot yet be removed cleanly and manual renaming, a pinned stack without a support matrix, and no ASVS mapping, threat model or evidence pack yet. Every condition links to an ADR, a guide section or an open TODO item, and none is already solved.
- [x] Rewrite the top of `README.md` so that, before **GitLab Delivery**, a first-time reader learns what the template is, who it is for, what it does (a five-step summary of the order-validation flow linking `docs/features.md#minimal-demonstration-flow`) and what it aims at, with a status line separating what ships today from roadmap work and a short **What it is not** list taken from ADR 0014. Point **Roadmap** at Product Direction too, give `docs/features.md` the same audience sentence, and group **Documentation** by reader (evaluators, architects, contributors, deployers, operators, reviewers, as ADR 0001 describes), adding the unlinked `docs/dns.md`.
- [x] Bring `docs/features.md` in line with done roadmap items it does not list yet (for example the ArchUnit rules, mutation testing, the manifest policy check, the HA and canary overlays, the Trivy scans with the source SBOM, the Markdown and link checks, and grouped Dependabot upgrades), fix passages that still call shipped behavior roadmap work (cache degradation, and "canary rollout or environment overlays" under **Current Technical Boundaries**), and drop the requests in `docs/architecture.md` › **Proposed ADRs For Roadmap Work** that are already decided (role mapping, event schema compatibility). Done when every completed Priority item has a features entry or a link to the guide that documents it, and every remaining boundary matches an open item.
- [x] Use one identity sentence wherever the repository describes itself, and check it in CI. The README's first sentence (plain text, at most 160 characters) also becomes the description in `pom.xml`, `swirlapp-web/package.json`, the meta description in `swirlapp-web/src/index.html`, the GitLab project description default in `infra/scripts/configure-code-quality.sh` (whose default topics also gain `template`), and the release description in `infra/scripts/ci-release.sh`. A new `infra/scripts/check-identity.py`, with its test, runs from `ci-verify.sh` and names the file that drifts; `docs/code-quality.md` lists these surfaces as the identity an adopter replaces.
- [x] Give both API documents and `/actuator/info` an identity and the running release. The Swagger UI shows springdoc's defaults (`OpenAPI definition`, `v0`), and both `application.yml` files hard-code `info.app.version: 1.0.0` while `VERSION` is 1.13.0. Take the version from the build, and give each service an OpenAPI title (`Swirl Demo App users API`, `Swirl Demo App orders API`), a short description of its step in the order-validation flow as the template's example service, the version, the GPL 3.0 license, and `externalDocs` pointing at `docs/features.md`. Tests assert the title, the Maven version and the license, and that `/actuator/info` reports the same version.
- [x] Make the running SPA name the app consistently and claim only what it does. The brand shows `DEV/APP` / `cluster lab` while its accessible name is `Swirl Demo App home` (WCAG 2.5.3 Label in Name), every route shares one tab title, and four statements are not backed by the code: creating an order "warms Redis" (it evicts the cache), every order card says "Event pipeline connected" whatever its status, and the header's "Platform online" and the footer's "Live reference environment" are fixed text. Show `Swirl Demo App` in the brand (keeping "cluster lab" as a small descriptor), give each route its own title, add a sentence on the login page saying this is the reference flow of a service template with a link to its README, explain each order status instead of the fixed card line, and remove or reword the unchecked claims. Cover it with unit specs, `e2e/home.spec.ts`, the accessibility suite and regenerated visual baselines.
- [x] Add a **Try The Flow** walkthrough to the README Quick Start: create a user, create an order for it and watch `PENDING` become `APPROVED`, then reach `REJECTED` without extra tooling (or say that it cannot be, rather than adding UI). Each step names where it shows up (the audit log line and its `traceId`, the Kafka topics, the Swagger UI) and links the pattern it demonstrates in `docs/features.md`. Extend `e2e/live-cluster.spec.ts` with the rejection path so the walkthrough stays true, and quote only statuses and log lines observed against the Compose stack.
- [ ] Add a `SECURITY.md` vulnerability-disclosure policy, which supplier reviews ask for: the supported releases, how to report privately, what reporters can expect and when, and links from `README.md` and `.gitlab/issue_templates/Security.md` *(reporting channel and supported releases waiting in Needs Input)*.

### Generator And Upgrade Stream

- [x] **ADR — distribution:** compare a templating generator with a stored answers file and three-way regeneration, a Maven archetype with an Angular schematic, and published starters only. The choice must let adopters receive later template changes; a one-shot copy does not. Builds on the initialization-script and starter items above. Decided in [ADR 0015](docs/adr/0015-template-distribution.md): Copier, with updates opened as merge requests by Renovate's `copier` manager, and runtime code moving into starters.
- [ ] Capability selection at generation (Kafka with outbox, Redis cache, Keycloak, generated API clients, web UI): unselected patterns are absent from the generated code rather than disabled by configuration.
- [ ] Versioned template releases with semantic versions, a changelog, an upgrade guide per major version and a long-term-support line.
- [ ] Template update merge requests: a scheduled job in each generated project compares its template version with the latest release and opens a merge request with the changes, migration notes and marked conflicts.
- [ ] Conformance check runnable in any generated project's CI: reports where the project departs from the template's security, observability and testing guarantees, as a score with explanations.

### Compliance Evidence

- [ ] OWASP ASVS level 2 mapping: each requirement points to the implementing code or configuration and to the test that proves it; generated projects inherit the mapping, and CI reports met, missing and not-applicable requirements.
- [ ] Threat model (STRIDE) of the reference flow with a data-flow diagram, regenerated for the capabilities a project selects. Done so far: [docs/threat-model.md](docs/threat-model.md) covers the reference flow and the delivery path with a data-flow diagram and one threat section per capability, and its open rows are logged in Bugs to fix and Needs Input; regenerating it per selected capability waits on capability selection at generation.
- [ ] Release evidence pack: SBOM, image signatures, test and coverage reports, Sonar gate, dependency and container scan results, the ASVS report and the threat model in one signed archive attached to each release (builds on the SBOM and signing item above).
- [ ] Secure development lifecycle template mapped to ISO/IEC 27001:2022 controls 8.25–8.29: review rules, branch protection, release approval and vulnerability-fix deadlines, with the CI checks that enforce them.
- [ ] Production-readiness review generated from automated checks (probes, resources, SLOs, alerts, runbooks, backups, disruption budgets) with a pass or fail report in CI.

### Enterprise Patterns (minimal domain, tested failure modes)

- [ ] Multi-tenancy pattern: tenant resolution from a token claim, PostgreSQL row-level security compared with schema per tenant, tenant-aware cache keys and Kafka headers, and tests proving cross-tenant access is denied.
- [ ] Idempotency keys for creating requests (`Idempotency-Key` header with stored responses), tested with concurrent retries.
- [ ] Zero-downtime schema changes (expand and contract) proven by a test that runs old and new versions against the same database during a rolling deployment.
- [ ] Relationship-based authorization with a policy engine beside role checks, added only with an example that roles cannot express.
- [ ] Internationalization pattern for the Angular UI and Problem Details messages (French and English).
- [ ] Generic Kubernetes target: generated projects deploy to any conformant cluster without the reference platform's onboarding contract, which stays an optional profile.

### Adoption And Offer

- [x] **ADR — licensing:** the owner kept GPL 3.0 unchanged for the template and generated code ([ADR 0013](docs/adr/0013-gpl-license.md)); `pom.xml` now declares it.
- [ ] Versioned documentation site with a pattern catalog: for each pattern, the problem, the failure mode it handles, the code, the tests, the runbook and how to remove it.
- [ ] Guided failure-mode demos built on the fault-injection tests above (broker loss, duplicate events, database restart, identity-provider outage), with the expected Grafana and log views, usable in workshops.
- [ ] Measure and publish the time from generation to a first verified production deployment.
- [ ] Commercial offer around the free template: support subscription, architecture reviews of generated services and training based on the guided demos.
