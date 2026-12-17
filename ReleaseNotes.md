<img align="right" width="250" height="47" src="docs/img/Gematik_Logo_Flag.png"/> <br/>

# Release Notes ZETA Guard Helm Charts

## Release 2.0.8

### added:

- `authserver.accessLog.enabled` (default `false`) and `authserver.accessLog.pattern` to switch the Keycloak HTTP access
  log on for diagnosis and choose its pattern.
- `ingressAuthAnnotations` (default `{}`) adds annotations to the `/auth` minion Ingress (`zeta-guard-auth`), which was
  the only minion without such a value. Separate from `ingressMinionAnnotations` (PEP and WebSocket minions), so the
  default rate limit there does not reach the realm endpoints. `nginx.org/location-snippets` cannot be set through it:
  the chart sets that annotation itself (`ssl-client-cert` header, revocation and admin denials) and wins over a value
  given here.
- `authserver.httpClient.establishConnectionTimeoutMillis` (default `5000`): connect timeout of Keycloak's default HTTP
  client, used for all outbound requests of the authserver. Before, Keycloak's default of -1 applied, so a
  request to an unresponsive host (e.g. a sectoral IDP named via `idp_iss`) waited for the operating system's TCP
  timeout.
- `pepproxy.emailBindingResourceSuffix` (default `/email-binding`) and the Terraform variable
  `email_binding_resource_suffix` (same default): path suffix that forms the audience of the reduced e-mail-binding
  token (`pepproxy.wellKnownBase` + suffix). Both must match; they are not wired together.
- SBOM: images used only by `helm test` hooks are marked with `scope: excluded` and the property `zeta:helm-hook: test`.
- `pepproxy.aslOcspSignerCert` (default `false`): trusts the certificates under the key `ocsp-signer-cert` of the
  `asl-identity` secret as signers of the OCSP response for the ASL signer certificate. Needed with a PEP image that
  verifies the response before stapling it, if the responder signs neither with the issuer certificate nor with a
  certificate that issuer issued for OCSP signing; without it such a PEP staples no response.

### changed:

- **BREAKING** No upgrade of an existing installation: the authserver 2.0.5 (Keycloak 26.8) cannot migrate the
  Keycloak database of an earlier version. Install this release with an empty Keycloak database and an empty
  notification-service database, delete the Terraform state and apply the Terraform configuration again.
- A_28960, A_25744: PEP and NIC access logs, the PEP `error_log` and the operator traces no longer carry client
  identifiers (client IP, user agent, referer, request target, client_id, user id). The PEP access log uses its own
  `log_format zeta_access` and the PEP `error_log` on stdout is limited to `crit`.
- Terraform: the realm's SMTP password (`smtp_auth_password`) is no longer persisted in the state. It is ephemeral and
  written through the provider's write-only argument; set it via `TF_VAR_smtp_auth_password` and increment the new
  variable `smtp_auth_password_version` to push a rotated password. **Requires keycloak provider `>= 5.11.0`.** Earlier
  state versions still contain the password, so rotate it once after the upgrade.
- The Keycloak HTTP access log of the authserver is off by default (A_25744, A_27260). Before, every request
  wrote a line with the client address and the request line including the query string (`client_id`, `login_hint`,
  `state`) to stdout, and the same line was exported through OTLP to the Diensthersteller's backend. Enabling it again:
  `authserver.accessLog.enabled: true`, preferably with a `pattern` without `%h` and `%r`. Even when enabled, the
  telemetry-gateway drops these lines in `filter/dienst_hersteller`, so they never reach the Diensthersteller's backend.
- updates PostgreSQL-Image to postgresql:17.12-standard-trixie
- The Secrets `ti-sim-token` and `ti-siem-token` are rendered without `data`, like `opa-gcp-token` (ANFTI2-1069): the
  chart no longer writes `data.token`, the new Job `token-renewer-initial-<revision>` fills the Secrets after every
  install and upgrade. An Argo CD `ignoreDifferences` entry for these Secrets is no longer needed.
- `mailcatcher`, `push-gateway` (with its PostgreSQL and Artemis) and `sekidp` (gsi-server, fedmaster) set a
  container security context that fits the `restricted` Pod Security Standard by default (`runAsUser: 1000`; on
  OpenShift set `runAsUser: null`).
- `cloud-sdk`, `busybox`, `python` (now 3.12.16), `prometheus` and `prometheus-config-reloader` images are pulled from
  the gematik registry.
- bumps nginx-ingress-controller chart to 2.9.2
- updates keycloak-zeta to 2.0.5, ngx_pep and nginx-ingress to 2.0.3, keychain-generator to 2.0.13
- test environment: updates hsm_sim to 2.0.3

### fixed:

- WebSocket locations generated from `pepproxy.nginxConf.proxyLocations` (`websocket: true`) answer a request whose
  `Upgrade` header names another protocol than `websocket` with HTTP 400. Before, every `Upgrade` was forwarded: with an
  upstream that accepts another protocol (for example `h2c` on Jetty or Undertow), a client with a valid token got a
  tunnel to the upstream on which the PEP checks nothing. WebSocket locations written by hand in
  `pepproxy.nginxConf.locations` need the same line, see `values.yaml`:
  `if ($http_upgrade !~* "^(websocket)?$") { return 400; }`
- The authserver's client management and e-mail endpoints (`/auth/realms/<realm>/zeta/...`) are only reachable through
  the PEP: closed on `authserver.adminHostname`, in the `master` realm and in every other realm or spelling; the
  ingress also clears client-supplied `ZETA-Client-Data`, `ZETA-User-Info`, `ZETA-PoPP-Token-Content` and
  `ZETA-Access-Token-Content` headers. Before, a forged `zeta-client-data` header was enough there.
- Terraform disables all required actions of the `zeta-guard` realm, ZETA Guard uses none of them. Before, a client
  could start e.g. `UPDATE_PASSWORD` via `kc_action` and give a SekIDP identity a local password.
- The PEP authenticates to the authserver with a generated shared secret (Secret `pep-authserver-shared-secret`, header
  `zeta-pep-auth`); the authserver believes `zeta-client-data` only together with it. Needs an authserver image that
  reads `KC_SPI_REALM_RESTAPI_EXTENSION__ZETA__PEP_SHARED_SECRET`. Set `authserver.pepSharedSecret` or
  `authserver.pepSharedSecretRef` when the chart is rendered without cluster access (`helm template`, Argo CD).
- The reduced e-mail-binding token (scope `zeta:email-verify`, issued before the e-mail binding and without an OPA
  decision) no longer carries the Guard audience. Since 2.0.2 it did, so the PEP accepted it at every Fachdienst
  location without `pep_require_scope` and PoPP, as the identity of the KVNR. Its audience is now
  `wellKnownBase` + `emailBindingResourceSuffix`, and only the three bind-email locations require it
  (`pep_require_aud`). Upgrade: apply the Terraform configuration together with the chart, otherwise the
  bind-email endpoints reject the token (audience mismatch). Running clients hold a binding token for at most 300 s.
- `gematik.tiSiem.idTokenAudience` now defaults to the client ID of the TI-SIEM endpoint; with the previous default (the
  TI-SIM client ID) TI-SIEM could reject all telemetry with `Invalid JWT audience`
- The ingress clears client-supplied `Sec-WebSocket-Key1` and `Sec-WebSocket-Key2` headers. Before, one anonymous
  request carrying both left a pooled connection to the authserver waiting for an 8-byte body, so the next client's
  request on it failed with 400. Operators with their own ingress must clear both headers there as well.
- `pepproxyMetricsExporterImage` defaults to the gematik registry again. Resolves ANFTI2-1122
- updates the ZETA SDK images (testdriver, nativedriver, android-testdriver) to 2.0.10: client registration against
  ZETA Guard 1.2.x/1.3.x works again (HTTP 400 since 2.0.9); `platform`, `product_id` and `product_version` are sent
  only if the guard supports API 2.x (`api_versions_supported`).

## Release 2.0.7

### added:

- `pepproxy.nginxConf.httpClientTimeoutInSeconds` (default 10) and `httpClientConnectTimeoutInSeconds` (default 2) for
  the PEP HTTP clients; the timeout also bounds ASL inner requests to the upstream.

### changed:

- Terraform no longer creates the software key `ecdsa-generated` (entity statement signing) when
  `hsm_token_signing_enabled = true`, and removes an existing one on the next apply: at the priority of the HSM key it
  could also sign tokens (ANFTI2-1107). The entity statement is signed with the HSM key (authserver 2.0.3 or newer)
- updates nginx-ingress chart to 2.9.0 (NIC 5.8.0)
- Request paths and queries no longer leave the cluster in PEP telemetry (A_27260, A_28783): PEP SERVER spans carry `http.route`, `url.path`/`url.query` are `REDACTED`, `url.scheme` is added; request targets are masked in nginx error and access log lines for TI-SIM and the Diensthersteller
- The path of decrypted ASL requests is no longer part of the telemetry; PEP spans
  of ASL requests show only the outer request to `/ASL`
- Security events (`authn_*`) and attack detections are no longer written to the standard output of the authserver
  and the PEP; they reach TI-SIEM via OTLP only (A_28960, A_28964). Needs authserver and PEP images with this change;
  documented in `docs/explanations/Telemetry.md`
- The PEP `access_log` skips the loopback hop of ASL requests (`if=$log_access`)
- **Needs ngx_pep with `$log_access`**: nginx does not start with an older image, roll out the image first or both together
- ⚠️ `authserver.provider.smcB.ocspFailClosed` now defaults to `true`: the SMC-B
  token exchange is also denied when the OCSP status cannot be determined. Set
  `false` for the previous fail-open behaviour, see
  [SMC-B OCSP revocation check](docs/how-to_guides/How_to_configure_authserver.md#smc-b-ocsp-revocation-check).
- The Keycloak event listener `jboss-logging` is no longer registered in the realm (A_25744): it wrote login
  and other error events with IP address, user id, client id and session id to stdout. The authserver no longer logs
  Keycloak standard events such as `LOGIN_ERROR`; the ZETA Guard listeners and their telemetry are unaffected
- Request bodies up to 50m are accepted (previously 1m): new `pepproxy.nginxConf.clientMaxBodySize`, applied to
  the PEP and its ingresses. `/ASL` needs a ngx_pep image newer than 2.0.1 for it
- Add `pepproxy.extraEnv` to inject additional env into the nginx container.
  This can be used to enable debug spans, for instance:
  ```
  pepproxy:
    extraEnv:
      # cave: exposes security-sensitive information. Only use in a test
      # environment for debugging purposes.
      - name: RUST_TRACE
        value: info,ngx_pep=debug
  ```
- Terraform can add new realm optional scopes (`pdp_scopes`, notification scopes)
  to clients already registered via DCR. Off by default
  (`sync_existing_client_scopes`): the sync reads every client of the realm, so
  enable it only for realms with few clients (limit: `sync_existing_client_scopes_max_clients`)
- Telemetry pipelines to the Diensthersteller no longer forward
  security-relevant trace data (A_28960)
- updates keycloak-zeta to 2.0.4, ngx_pep and nginx-ingress to 2.0.2, notification-service and
  notification-keychain-generator to 2.0.3, keychain-generator to 2.0.11
- test environment: updates hsm_sim to 2.0.2
- updates the ZETA SDK images (testdriver, nativedriver, android-testdriver):
  - 2.x (2.0.9):
    - OCSP revocation check fixed (ANFTI2-1098)
    - response headers are no longer missing in the async HTTP API (ANFTI2-1094)
    - Bouncy Castle 1.87, fixing nine vulnerabilities (CVE-2026-103606 and CVE-2026-103610 to CVE-2026-103617)
    - mitigation of CVE-2026-114938 (Java4Shell) in the testdriver image
    - PoPP tokens are fetched from the test generator automatically, with `POPP_TOKEN` as fallback
    - a wrong OTP during e-mail binding (`invalid_otp`) asks for the OTP again instead of failing the authentication (ANFTI2-1080)
    - Android: the software posture includes `ro.product.first_api_level` (ANFTI2-1118)
    - one log level for SDK and HTTP logs; at INFO and below, tokens and DPoP proofs no longer reach the log
  - 1.3.x (1.3.5):
    - only the Bouncy Castle security update to 1.87

## Release 2.0.6

### changed:

- authserver image `2.0.3`: entity statement always signed with the HSM key when HSM token signing is configured
  (ANFTI2-1107); OpenJDK 21.0.13.1 (CVE-2026-114938)
- authserver JVM runs with `-XX:-UseBASE64Intrinsics` (added to `JAVA_OPTS_APPEND`)
  as mitigation for the OpenJDK vulnerability advisory of 2026-11-17. If you
  set `JAVA_TOOL_OPTIONS` on the authserver manually via `kubectl`, you can
  remove the variable after the upgrade.

## Release 2.0.5

### fixed:

- OPA bundle signature verification is no longer skipped when `opa.bundle.verification.keyId` is empty; rendering now fails instead (set the keyId or disable verification explicitly)

## Release 2.0.4

### changed:

- updates the ZETA SDK test drivers (testdriver, nativedriver, android-testdriver) to 2.0.6
- updates tiger-proxy to `fork-2.0.4` and zeta-cert-validation-mock to 2.0.4

## Release 2.0.3

### added:

- Security KPI `zeta_guard_kpi.impossible_travel_24h` (A_25484-03): number of impossible travel
  rejections of the PEP, broken down by `user.roles` (`Versicherter`, `Leistungserbringer`,
  `Unbekannt`). Counted from the PEP's attack log event (`attackDetection.type=impossible_travel`),
  which carries `user.roles` since ngx_pep 2.0.1; needs a PEP that sets both. Country and
  place are not part of it yet.

### changed:

- **BREAKING** `pepproxy.hsmProxyAddr`: the PEP's `ossl_hsm` provider now honours the scheme of
  the address. `https://` connects with TLS and verifies the HSM Proxy's certificate; `http://`
  or an address without a scheme is only accepted for a loopback address. With a plain-text
  address to another host the PEP does not start. The new
  `pepproxy.hsmProxyPlainTextAccepted: true` (`HSM_PROXY_ALLOW_PLAINTEXT=1`, default `false`)
  restores the previous plain-text behaviour; set it only where the network itself protects the
  channel, e.g. `hsm-sim` in a test cluster.
- the KPI metrics helper CronJob pushes `zeta_guard_kpi.impossible_travel_24h` as one data point per
  `user.roles` instead of a single total, so the breakdown reaches the TI-SIEM (A_25484-03). All
  other KPIs are unchanged (one total data point). A role without events that day has no data
  point. The rounded total is distributed to the roles (largest remainder), so the values add up
  to the total reported before.
- the PEP requires the scope `zeta:email-binding` in addition to `zeta:email-verify` for
  `POST /auth/realms/zeta-guard/zeta/identity/bind-email`; `.../resend` and `.../verify` are
  unchanged and have their own locations in the PEP configuration
- the client policy profile `zeta_client_policy_profile` gets the executor
  `reject-implicit-grant`: implicit and hybrid authorization requests are
  rejected, registrations with `response_types` `token` get the implicit flow
  switched off. See
  [How to upgrade ZETA Guard](docs/how-to_guides/How_to_upgrade_ZETA_Guard.md)
- default database volume `cloudnativePg.storage.size` and
  `keycloak-db.cluster.storage.size` is 32Gi (was 10Gi), a
  size of 10Gi might run full with many registered clients. `docs/how-to_guides/How_to_manage_authserver_DB.md`
  now explains how to size the volume and recommends a separate WAL volume
  (`walStorage`) for production. In a VAU (`authserver.dbEnc.enabled: true`) the
  integrity checks need about three times the space per client, 64Gi are
  recommended there
- Updated telemetry attributes attached to security KPIs signifying
  `Versicherter`, `Leistungserbringer` and `Unbekannt`.
- updates keycloak-zeta to 2.0.2, ngx_pep and nginx-ingress to 2.0.1, notification-service and
  notification-keychain-generator to 2.0.2
- updates zeta-telemetry-gateway to v0.157.1
- test environment: updates hsm_sim to 2.0.1, the test drivers to 2.0.5, tiger-proxy to `fork-2.0.3`
  and zeta-cert-validation-mock to 2.0.3

### fixed:

- Reporting of security KPIs now go directly to TI SIEM in addition to prometheus. The 24h sum through prometheus is now **deprecated**.

## Release 2.0.2

### added:

- `authserver.config.entityStatement.redirectUris` (optional) sets the
  `redirect_uris` of the authserver's entity
  statement statically (env `ENTITY_STATEMENT_REDIRECT_URIS`, A_25656). Empty,
  they are still derived from the realm's
  SekIDP clients
- the authserver's entity statement carries `metadata.federation_entity`
  (gemSpec_IDP_Sek, Tab. 28) with `name` and
  `organization_name` from `authserver.config.entityStatement.clientName` and
  `.organizationName`
- `notificationService.sealing.*` for the keychain of the notification-service:
  `keychainFileName` (default `/keychain/keychain.json`), `rotationInterval`, the init container
  hooks `initContainerProvideKeys` and `initContainerStoreKeys`, and the `keychainGenerator` init
  container (`enabled`, `kekId` required while it runs, `extraVolumeMounts`, image
  `notification-keychain-generator`). Plus `notificationService.extraVolumes` and
  `notificationService.extraVolumeMounts`, which carry the keychain, e.g. from a Secret. See "HSM-backed sealing" in
  [How to configure the notification service](docs/how-to_guides/How_to_configure_notification_service.md).

### changed:

- **Breaking:** `notificationService.hsm.kek.dekKeyId`, `notificationService.hsm.kek.pseudonymKeyId` and
  `notificationService.sealing.dekCacheSize` are removed; the chart fails the render when they are
  still set. With sealing on, the chart needs a notification-service build with the keychain, and
  records sealed by an earlier build no longer open: start from an empty database.
- `opa-rollout-restart-cronjob`: memory limit 256Mi (was 64Mi, too small for
  kubectl), `concurrencyPolicy: Forbid`, 5-minute `activeDeadlineSeconds`,
  kubectl `--request-timeout`
- token-renewer CronJobs (`opa-`, `ti-siem-`, `ti-sim-`): `concurrencyPolicy:
  Forbid` and `activeDeadlineSeconds`, so stuck runs no longer pile up

## Release 2.0.1

### added:

- `notificationService.rs.mtls.enabled` (default `true`) switches the RS
  client-certificate check; `/notification-service-rs` is blocked on the public ingress.

### changed:

- updates testdriver-smcb, testdriver-oidc, nativedriver and androiddriver to 2.0.1

### fixed:

- mailcatcher keeps only the newest 1000 messages (`messagesLimit`)

## Release 2.0.0

### added:

- authserver adds `zeta-guard-admin-events` and `zeta-guard-notifications` (new)
  listeners. They report client management-related events to the log and notify
  users, respectively
- Client management of mobile users (`/zeta/clients`, `/zeta/identity/email`) is served through the
  PEP (scope `zeta:client-management`, DPoP, no PoPP) when `authserver.config.oidcFlowEnabled` is set;
  tiger-proxy route included. The corresponding authserver paths under `/auth/realms/zeta-guard/zeta/`
  are closed (Ingress / tiger-proxy → PEP → `404`). The registration's `bind-email/*` endpoints are served
  through the PEP too (reduced binding token with scope `zeta:email-verify`), on their unchanged path.
- New terraform vars to configure TLS, STARTTLS and auth for SMTP server.
  Resolves ANFTI2-1040.
- `notificationService.historyRetention` (default unset -> the service's
  `P30D`, `NOTIFICATION_HISTORY_RETENTION`): after the first recorded
  notification, a device's complete message history is erased once this
  duration has passed; the next notification restarts it. Needs a
  notification-service build with the history retention; older builds ignore
  it.
- Set up telemetry export from notification-service to telemetry-gateway.
  (A_27492-02)
- Disabled access log of notification-service to prevent logging of KVNRs and
  Telematik-IDs. (A_29990)
- ability to retain {authorization,dpop,popp} headers during forwarding via
  `pepproxy.nginxConf.proxyLocations.*.retain.{authorization,dpop,popp}` (boolean), e.g.:

  ```yaml
  - path: /
    upstream: http://fachdienst:8080
    upstreamPath: /
    retain:
      authorization: true
  ```
- `authserver.dbEnc.automaticCryptoUpdatesEnabled` (default `false`): 
  if enabled, automatically starts a key rotation of the VAU DB if 
  chnages to the keychain configuration are detected. Requires 
  `integrityChecksEnabled`.
- `authserver.dbEnc.{futureKeychainFileName, previousKeychainFileName}`: 
  specify the future keychain to use and the previously used keychain during a 
  VAU DB key rotation.
- Terraform variable `sekidp_client_id` (default empty): the `client_id` of the
  `zeta-sekidp-oidc` IdP, i.e. the realm's public issuer. It used to be derived
  from `keycloak_url` only, which is the admin hostname wherever Terraform goes
  through it — gsi-server then could not fetch the realm's entity statement.
  Set it in that case; empty keeps the previous derivation.
  See [How to configure the SEK-IDP / Fedmaster test chart](docs/how-to_guides/How_to_configure_sekidp.md#the-idps-client_id-sekidp_client_id).
- `mailcatcher.ingressEnabled` (default `false`): optional direct Ingress for the
  MailCatcher web UI at `httpPath`, for stages without tiger-proxy.
- SBOM: every chart tarball now ships a CycloneDX 1.6 inventory of its container
  images (name, tag, digest, registry) as `sbom.cdx.json`; the umbrella tarball is
  published as well. Structure and properties: see the user manual,
  "SBOM der ZETA-Guard-Lieferung".
- `authserver.dbPool.maxLifetime` (default `PT30M`): recycles every pooled JDBC
  connection after this long, so a socket orphaned by a CloudNativePG switchover
  cannot sit in the pool indefinitely. Keycloak's own default for PostgreSQL is
  unlimited.
- `authserver.db.urlProperties` (default `{ socketTimeout: 120, tcpKeepAlive:
  true }`): pgjdbc parameters appended to `KC_DB_URL` as query parameters. Raise
  `socketTimeout` for a release with a heavy schema migration — it bounds every
  statement, Liquibase DDL included. `connectTimeout` and `targetServerType` are
  rejected at render time: naming either in the URL makes Keycloak stop
  injecting its own default for the other.
- `timeoutSeconds` on all three `authserver.probes` (default `5`), and
  `values.schema.json` now requires it. Left unset, Kubernetes applies its own
  default of **1 s**. That is too tight for the readiness probe: Agroal's
  `invalidCount` never resets, so from the first evicted connection onwards
  Keycloak answers every readiness probe with a real database round-trip instead
  of from pool metrics — and a 1 s budget flaps under load. The upper bound is
  Agroal's acquisition timeout (`PT20S`).
  See [How to configure the authserver](docs/how-to_guides/How_to_configure_authserver.md#probes).
- `authserver.dbPool.{validationQueryTimeout,backgroundValidationInterval,
  foregroundValidationInterval,idleRemovalInterval}` and defaults for
  `authserver.db.urlProperties` (`socketTimeout: 120`, `tcpKeepAlive: true`).
  Together these are what makes the authserver survive a database failover.
  See [How to configure the authserver](docs/how-to_guides/How_to_configure_authserver.md#connection-resilience-and-database-failover).
- `pepproxy.nginxConf.pepInternalUrl`: cluster-internal address of the
  authserver, used only for OIDC discovery and the JWKS fetch. Previously both
  followed the public `pepIssuer` and left the cluster through the ingress.
  `pepIssuer` stays the expected `iss`, tokens are unaffected. **Off by
  default**; set it e.g. to the `authserver` Service,
  `http://authserver/auth/realms/zeta-guard`.
  See [How to configure the authserver](docs/how-to_guides/How_to_configure_authserver.md).
- `pepproxy.nginxConf.pepRevocationUrl`: session revocation endpoint of the
  authserver, previously hardcoded. Defaults to `pepInternalUrl` (or the
  `authserver` Service) plus `/zeta-guard-revocation`.
- `pepproxy.hostAliases`: extra `/etc/hosts` entries for the PEP pod in native
  Kubernetes form, merged with the `global.enableDNSRedirect` entries. Supported
  replacement for driving PEP name resolution through `global.dns.redirects`,
  which is scoped to tiger-proxy/OCSP test routing.
- `notificationService.hsm.*`: HSM Proxy wiring for the notification-service — All
  optional; unset values keep the service defaults, but are only relevant if sealing is enabled.
  Needs a notification-service build that implements the `hsm-proxy.*` properties — 1.3.0 and 1.3.2
  ignore them, current `main` builds and future version implement them.
- `notificationService.sealing.dekCacheSize`: how many unpacked DEKs are kept
  in memory (`NOTIFICATION_PERSISTENCE_SEALING_DEK_CACHE_SIZE`), unset -> the
  service default, must be 1 or larger. `sealing.enabled: true` now requires
  `notificationService.hsm.endpoint`.
- `notificationService.env.encryptionEnabled`: toggles encryption of push
  notification payloads when the notification-service dispatches them.
- Added default configuration for optional `tail_sampling` processor for TI-SIM.
- Added disclaimers regarding the chart-development-only `Makefile`.
- `authserver.resourceServerMtls` (default off): mTLS for resource servers
  calling `GET /auth/realms/<realm>/zeta/userinfo/email`, which now releases the
  verified email of a mobile user. When enabled, the master ingress requests an
  optional client certificate on `authserver.hostname`
  (`ssl_verify_client optional_no_ca`, prepended to any
  `ingressMasterAnnotations."nginx.org/server-snippets"`). The authserver then
  validates the chain against `resourceServerMtls.truststore`, or against
  Keycloak's HTTPS truststore if that is left empty. Requires
  `authserver.config.oidcFlowEnabled: true`. Browsers with client certificates
  installed may show a certificate picker on that host.

### changed:

- **BREAKING** With `authserver.config.oidcFlowEnabled`, `provisioningProcessor.federationMaster`
  must be enabled (with `environment`); the authserver reads the Fedmaster URL from the
  provisioned `federation-master.json`. Terraform `sekidp_fedmaster_url` is removed.
- updates nginx/nginx-prometheus-exporter to 1.5.3
- updates OPA-Image to 1.21.3-static
- Enabled `pepproxy.nginxConf.noTravel` by default as required per spec.
  This basically fixes a session to an ip address.
- *Action required* only relevent to users of nginx ingress: To sufficiently
  comply with A_26668-02, we had to set a default rate limit. If you have not
  configured your own rate limit yet, you will probably need to set values that
  fit your installation. See
  `ingressMinionAnnotations.nginx.org/limit-req-rate`,
  `ingressMinionAnnotations.nginx.org/limit-req-key` and
  `ingressMinionAnnotations.nginx.org/limit-req-zone-size`.
- updates nginx-ingress chart to 2.8.0 (NIC 5.7.0)
- updates keycloak-zeta, ngx_pep, nginx-ingress, provisioning-processor and notification-service to 2.0.0
- updates keychain-generator to 2.0.10
- updates testdriver-smcb, testdriver-oidc, nativedriver and androiddriver to 2.0.0
- updates testfachdienst and zeta-tls-test-tool-service to 2.0.0, tiger-proxy to fork-2.0.0
- **BREAKING** sekidp (A_26973-03): the `zeta-sekidp-oidc` IdP additionally
  requests `urn:telematik:geburtsdatum`, so the sectoral IDP releases the
  insured
  person's consent-dependent `birthdate`. Re-issue
  `sekidp.gsiServer.entityStatementAboutRp` with that scope — gsi-server rejects
  the PAR otherwise (`invalid_scope`, "exceeds scopes found in entity
  statement").
  See [How to configure the SEK-IDP / Fedmaster test chart](docs/how-to_guides/How_to_configure_sekidp.md).
- sekidp: `gsi-server` and `gsi-fedmaster` use a `startupProbe` instead of a
  fixed 45 s `initialDelaySeconds`, configurable via `sekidp.<component>.probes`.
  Each pod was ready ~50 s after its container started, the two in sequence;
  now as soon as actuator answers.
- Authserver init container `keycloak-build` is now `keycloak-copy`: it only
  copies `/opt/keycloak` into the pod volume, the `kc.sh build` that `startup.sh`
  runs anyway before `start --optimized` is no longer done twice (~30 s less per
  start). Default `authserver.initContainer.resources` shrank accordingly.
- The `/auth` ingress always sets `ssl-client-cert` to the TLS client
  certificate (`$ssl_client_escaped_cert`), so a client can no longer send that
  header itself. The bundled NIC also strips it in `more_clear_input_headers`.

- ⚠️ `opa.simulation.bundle.resource` is now required with bundle mode and
  simulation enabled. The `-sim` tag suffix appended to `opa.bundle.resource` is
  gone:
  gematik names simulation bundles differently per environment, so the derived
  reference 404ed. See [OPA](docs/reference/OPA.md#simulation-settings).
- `notificationService.env.persistenceSealingEnabled` moved to
  `notificationService.sealing.enabled`, next to the new
  `sealing.dekCacheSize`. The chart fails the render with a pointer when the
  old path is still set.
- The `/authorize` response redirects to the
  SekIDP directly instead of redirecting through the cookie-bound
  `/broker/zeta-sekidp-oidc/login`.
- SekIDP flow: The IdP's `first_broker_login_flow_alias` is removed. Keycloak's
  `SekIDPIdentityProvider` provisions user and Federated Identity itself on
  first login.
- PEP proxy access log: with `pepproxyTracingEnabled: true`, each line now ends
  with `trace_id=<id> span_id=<id>` (OpenTelemetry trace context). Untraced
  requests log empty IDs. With tracing disabled the format is unchanged. The
  telemetry gateway copies them into the OTLP log record's `TraceId`/`SpanId`.
- tiger-proxy image pinned in the umbrella and chart defaults instead of `latest`;
  per-stage overrides dropped.
- The Terraform variable `keycloak_namespace` is only required when
  `use_kubernetes = true`. Local mode reads it nowhere, yet it still made
  `terraform plan` fail with `The argument "keycloak_namespace" is required`.
  See
  [How to configure the authserver](docs/how-to_guides/How_to_configure_authserver.md).
- `enable_sekidp = true` no longer requires `use_kubernetes = true`.
  See [How to configure the SEK-IDP / Fedmaster test chart](docs/how-to_guides/How_to_configure_sekidp.md).
- gsi-server/gsi-fedmaster bumped to 8.5.1: `gsi-server` now validates authserver via a locally mounted entity
  statement (`sekidp.gsiServer.entityStatementAboutRp`).
  See [How to configure the SEK-IDP / Fedmaster test chart](docs/how-to_guides/How_to_configure_sekidp.md).
- Terraform no longer writes the `sekidp-rp01-pubkey` Secret (gsi-server 8.5.1
  gets the entity statement mounted directly, see above). The Kubernetes
  provider and the Terraform variable `config_path` are removed with it.
  (`sekidp-removed.tf`) drops the Secret from the state on the next
  `make config` without touching the cluster.
- new opt-in `keycloak-db.enabled` to provision `keycloak-db` via the upstream
  `cloudnative-pg/cluster` chart instead of the hand-rolled template. Disabled by
  default. Switching it on an already-running, populated cluster triggers a short
  (~3 min on a local test), controlled database restart — no data loss, but plan a
  maintenance window for the switch on a production stage.
- Span attributes from outdated versions of OpenTelemetry's sematic conventions
  will be migrated to their new attribute names across **all** trace
  pipelines – not just the TI-SIEM- and TI-SIM-pipelines.
- Strip embedded metrics from policy engine (OPA) logs before export to TI-SIEM.
- updates zeta-telemetry-gateway to v0.157.0
- `testdriver` was split into `testdriver-smcb` and `testdriver-oidc` with dedicated, prefix ingress routes (`/td-smcb` and `/td-oidc`),
  both variant now only support their respective authentication flows which allows for testing SMCB and OIDC auth with the need to redeploy.
- BREAKING: during testdriver split the `/oidc` route was migrated to `/td-oidc/oidc` of the `testdriver-oidc` and does not longer exists on 
  the ingress of the `testdriver-smcb`
- Resolves part of ANFTI2-902. Default values for VAU DB encryption are now fine
  and can be used without further adjustments. **Action required** remove all
  overrides of the following values if you have any:
    - `authserver.dbEnc.columnEncryptionEnabled`
    - `authserver.dbEnc.integrityChecksEnabled`
    - `authserver.dbEnc.integrityRowChecksEnabled`
    - `authserver.dbEnc.integrityTableChecksEnabled`
    - `authserver.dbEnc.periodicRowChecksEnabled`
    - `authserver.dbEnc.lockdownOnError`
    - `authserver.dbEnc.shutdownOnError`

  Only do this on a fresh database or one already converted with these features.
  A database converted while they were `false` (plaintext rows, conversion
  state `DONE`) is never re-converted: the authserver fails with
  `Decryption failed` and crash-loops. Such stages must either keep the
  `false` overrides or wipe the database before switching.

### fixed:

- `local-test/values.local.yaml`: `sekidp.gsiServer.entityStatementAboutRp`
  re-issued with the `urn:telematik:geburtsdatum` scope and the additional
  redirect URI `de.gematik.zeta://oidc`; the previous statement made gsi-server
  reject the PAR with `invalid_scope`.
- sekidp Ingress: with `sekidp.routeViaTigerProxy: false` the `/sekidp` and
  `/sekidp-fedmaster` prefixes reached gsi-server/gsi-fedmaster unchanged, which
  only serve at `/` — every external request (entity statements, PAR, the
  authserver's federation lookup) answered `404`. The direct route now strips
  the prefix like the tiger-proxy route always did. Stages routing via
  tiger-proxy are unaffected.
- Terraform: keycloak provider constraint raised to `>= 5.9.0`; older
  providers fail with `The attribute client_secret is required`. A stale
  `.terraform.lock.hcl` keeps the old version pinned — delete it and re-run
  `terraform init`.
- **The authserver's liveness probe now targets `/auth-mgmt/health/ready/`.**
  `/health/live` never touches the database, so it could not observe a wedged
  datasource — the pod stayed `Running` and needed a manual restart
  (ANFTI2-881). The liveness probe deliberately stays on the DB-independent
  `/health/live`: making it database-aware would fail it on every authserver pod
  at once during an outage and restart them all, which is why the pool
  recovering
  on its own is the fix rather than a kubelet restart.
- Probe defaults retuned and `timeoutSeconds: 5` set on all three. Leaving it
  unset meant Kubernetes' **1s** default, which flaps: Agroal's `invalidCount`
  never resets, so after the first evicted connection Keycloak performs a real
  database check on every readiness probe instead of answering from pool
  metrics.
  `startup.failureThreshold` raised to 60 (300s) — the previous 100s was tight
  for a cold database plus Liquibase.
- with `networkPolicy.enabled: true`, egress NetworkPolicies for OPA, PEP
  proxy, authserver, opa-simulation and the kpi-metrics-helper CronJob never
  matched telemetry-gateway's pods, silently blocking all telemetry egress to
  it — the podSelector used the vendored chart's literal name
  `opentelemetry-collector`, but telemetry-gateway's Chart.yaml `alias:`
  renders its actual pod label as `telemetry-gateway`. Selectors now match on
  the correct label via a shared `telemetryGateway.selectorLabels` helper.
- the three sekidp entity-statement scripts sent the Keycloak admin credentials
  with plain `-d`, so a password containing `&`, `=`, `+`, `%` or a space failed
  to authenticate. They now use `--data-urlencode`, like every other script in
  `terraform/authserver/scripts/`.
- `data.external.manage_policies` referenced `scripts/managePolicies.sh` without
  the `${path.module}/` prefix, so it only resolved while terraform ran from
  inside `terraform/authserver`. Now module-relative, as every other script
  reference in the module already was.
- When using a HSM for ASL, it is not required to provide a TLS cert for PEP
  anymore. Fixes ANFTI2-959
- New Terraform variables `sso_session_idle_timeout` and
  `sso_session_max_lifespan` (default `24h`, previously Keycloak's 30m/10h) keep
  the authserver session alive for the policy's refresh-token TTL; refreshing an
  idle client no longer returns `400 invalid_grant` "Session not active".
  See [How to configure the authserver](docs/how-to_guides/How_to_configure_authserver.md#session-lifetime).

## Release 1.3.8

### changed

- updates PostgreSQL-Image to postgresql:17.12-standard-trixie
- Add IngressMinionAnnotations to ingress-auth.yaml
- Bouncy Castle Upgrade auf 1.87 - CVE-2026-103611
- updates authserver image `1.3.6`
- updates pepproxy image `1.3.7`
- update nginx-ingress image `1.3.7`

### fixed:

- telemetry-gateway image: `tag: "v0.157.1"` is set again next to the digest
  (commented out since 1.3.6)
- config changes are not always applied by Terraform

## Release 1.3.7

### changed:

- authserver image `1.3.5`: OpenJDK 21.0.13.1 (CVE-2026-114938)
- pepproxy image `1.3.6`: ASL HTTP request smuggling fix (CWE-444), nginx 1.31.9
- nginx-ingress image `1.3.6` (NIC 5.8.0)
- keychain-generator image `2.0.4-1`: OpenJDK 27.0.1.1 (CVE-2026-114938)
- updates nginx-ingress chart to 2.9.0 (NIC 5.8.0)

## Release 1.3.6

### added:

- `pepproxy.nginxConf.pepInternalUrl`: cluster-internal authserver address for
  OIDC discovery and the JWKS fetch only; `pepIssuer` stays the expected `iss`.
  Off by default, needs a PEP image newer than 1.3.4. See
  [How to configure the authserver](docs/how-to_guides/How_to_configure_authserver.md).
  Resolves ANFTI2-477
- `pepproxy.hostAliases`: extra `/etc/hosts` entries for the PEP pod, merged
  with the `global.enableDNSRedirect` entries.
- new terraform vars `smtp_starttls`, `smtp_ssl`, `smtp_auth_username` and
  `smtp_auth_password` to configure STARTTLS, SSL and auth for the SMTP server.
  Resolves ANFTI2-1040

### changed:

- **BREAKING** `pepproxy.hsmProxyAddr`: the PEP's `ossl_hsm` provider now honours the scheme of
  the address. `https://` connects with TLS and verifies the HSM Proxy's certificate; `http://`
  or an address without a scheme is only accepted for a loopback address. With a plain-text
  address to another host the PEP does not start. The new
  `pepproxy.hsmProxyPlainTextAccepted: true` (`HSM_PROXY_ALLOW_PLAINTEXT=1`, default `false`)
  restores the previous plain-text behaviour; set it only where the network itself protects the
  channel, e.g. `hsm-sim` in a test cluster.
- ⚠️ `authserver.provider.smcB.ocspFailClosed` now defaults to `true`: the SMC-B
  token exchange is also denied when the OCSP status cannot be determined. Set
  `false` for the previous fail-open behaviour, see
  [SMC-B OCSP revocation check](docs/how-to_guides/How_to_configure_authserver.md#smc-b-ocsp-revocation-check).
- Terraform can add new realm optional scopes (`pdp_scopes`, notification scopes)
  to clients already registered via DCR. Off by default
  (`sync_existing_client_scopes`): the sync reads every client of the realm, so
  enable it only for realms with few clients (limit: `sync_existing_client_scopes_max_clients`)
- ⚠️ `opa.simulation.bundle.resource` is now required with bundle mode and
  simulation enabled. The `-sim` tag suffix appended to `opa.bundle.resource` is
  gone:
  gematik names simulation bundles differently per environment, so the derived
  reference 404ed. See [OPA](docs/reference/OPA.md#simulation-settings).
  Resolves ANFTI2-983
- authserver image `1.3.4`, pepproxy image `1.3.5`, nginx-ingress image `1.3.5` (NIC 5.7.0)
- testdriver and nativedriver image `1.3.4`
- updates nginx-ingress chart to 2.8.0 (NIC 5.7.0)
- updates OPA-Image to 1.21.3-static
- updates nginx/nginx-prometheus-exporter to 1.5.3. Resolves ANFTI2-673
- updates telemetry-gateway to "v0.157.1". Resolves ANFTI2-951
- `opa-rollout-restart-cronjob`: memory limit 256Mi (was 64Mi), no overlapping runs and a 5-minute
  `activeDeadlineSeconds`; token-renewer CronJobs get the same guards
- pepproxy gets a default `containerSecurityContext` (nginx and metrics sidecar), overridable.
  Resolves ANFTI2-969
- the client policy profile `zeta_client_policy_profile` gets the executor
  `reject-implicit-grant`: implicit and hybrid authorization requests are
  rejected, registrations with `response_types` `token` get the implicit flow
  switched off. See
  [How to upgrade ZETA Guard](docs/how-to_guides/How_to_upgrade_ZETA_Guard.md)
- authserver JVM runs with `-XX:-UseBASE64Intrinsics` (added to `JAVA_OPTS_APPEND`)
  as mitigation for the OpenJDK vulnerability advisory of 2026-11-17
  (CVE-2026-114938). If you
  set `JAVA_TOOL_OPTIONS` on the authserver manually via `kubectl`, you can
  remove the variable after the upgrade.
- ⚠️ with `authserver.adminHostname` set, `/auth/realms/master` on the public
  hostname now answers `403`; `terraform apply` pins the master realm's
  `frontendUrl` to the admin hostname so the Admin Console login keeps working —
  run it before the Helm upgrade. See
  [How to configure authserver](docs/how-to_guides/How_to_configure_authserver.md).
  Resolves ANFTI2-908
- PEP proxy access log: with `pepproxyTracingEnabled: true`, each line now ends
  with `trace_id=<id> span_id=<id>` (OpenTelemetry trace context). Untraced
  requests log empty IDs. With tracing disabled the format is unchanged. The
  telemetry gateway copies them into the OTLP log record's `TraceId`/`SpanId`.
- authserver init container `keycloak-build` is now `keycloak-copy` and only
  copies `/opt/keycloak`; `startup.sh` runs `kc.sh build` once instead of twice.
  Default `authserver.initContainer.resources` reduced, values keys unchanged.
  Resolves ANFTI2-976
- The Terraform variable `keycloak_namespace` is only required when
  `use_kubernetes = true`. Local mode reads it nowhere, yet it still made
  `terraform plan` fail with `The argument "keycloak_namespace" is required`.
  See
  [How to configure the authserver](docs/how-to_guides/How_to_configure_authserver.md).
  Resolves ANFTI2-863
- authserver survives a database failover. Resolves ANFTI2-881. New values
  `authserver.db.urlProperties` (pgjdbc parameters appended to `KC_DB_URL`,
  default `socketTimeout: 120`, `tcpKeepAlive: true`) and
  `authserver.dbPool.{maxLifetime,validationQueryTimeout,backgroundValidationInterval,foregroundValidationInterval,idleRemovalInterval}`.
  See
  [How to configure authserver](docs/how-to_guides/How_to_configure_authserver.md#connection-resilience-and-database-failover)
- ⚠️ authserver probe defaults changed: liveness/readiness `periodSeconds` 10
  (was 5), liveness `failureThreshold` 3 (was 5), startup `failureThreshold` 60
  (was 20, i.e. up to 300s). `timeoutSeconds: 5` is set on all three probes and
  required by `values.schema.json`; the liveness probe stays on `/health/live`.
- ⚠️ `authserver.db.urlProperties.socketTimeout` bounds every statement,
  Liquibase DDL included. Raise it before an upgrade with a heavy schema
  migration, otherwise the Liquibase lock stays held.
- with `pepproxy.hsmProxyAddr` set (ASL via HSM), the PEP TLS listener on 8443 is
  only rendered if `pepproxy.hsmTlsCert` and `pepproxy.hsmTlsKeyId` are set. Both
  have defaults, so it is only dropped when both are explicitly emptied.
  Resolves ANFTI2-959
- new terraform vars `sso_session_idle_timeout` and `sso_session_max_lifespan` (default `24h`, previously Keycloak's
  30m/10h) keep the authserver session alive as long as the refresh token; effective after `terraform apply`.
  Resolves ANFTI2-1013, ANFTI2-727
- docs: the egress categories `ocspCabForum`, `ocspSmcbTsp` and `ocspTiPki` are described in
  [How to configure NetworkPolicies](docs/how-to_guides/How_to_configure_NetworkPolicies.md).
  Resolves ANFTI2-884

### fixed:

- `terraform/authserver/scripts/kc-admin-env.sh` printed Keycloak admin
  credentials with non-ASCII characters (`£`, `€`, …) as `$'…'`, which `dash`
  (`/bin/sh` on Debian/Ubuntu) cannot `eval`; it now prints POSIX single quotes.
  Resolves ANFTI2-1011, ANFTI2-862

## Release 1.3.5

### changed:

- bumped pep version to `1.3.4` to include important security hotfix.

## Release 1.3.4

### changed:

- bumped authserver version to `1.3.3` to include important security hotfix.

## Release 1.3.3

### changed:

- pepproxy image `1.3.3` (hardened ASL subrequest target URL handling)

## Release 1.3.2

### ⚠️ breaking — read before upgrading from 1.3.0/1.3.1:

- keycloak-zeta 1.3.2 fixes the identifier casing in the `ZETA_USER_DATA`/
  `ZETA_CLIENT_DATA` Liquibase migration. The already-applied
  changesets were edited in place, so their checksums changed: **every stage
  installed with 1.3.0/1.3.1 must, before upgrading, drop the `ZETA_USER_DATA`/
  `ZETA_CLIENT_DATA` tables AND delete the file's Liquibase bookkeeping**
  in the plugin's own `databasechangelog_zeta_guard` table — dropping alone is not
  enough, the stored checksums still fail validation and the authserver does not start:
  ```sql
  DROP TABLE IF EXISTS zeta_client_data, zeta_user_data CASCADE;
  DELETE FROM databasechangelog_zeta_guard WHERE filename LIKE '%jpa-changelog-26.6.3%';
  ```
  On startup the migration then re-runs and recreates both tables. Registered
  DCR clients are lost by the drop and have to re-register.

### added:

- `telemetryGatewaySendingQueuePVCAccessModes` (default `[ReadWriteOnce]`) and
  `telemetryGatewaySendingQueuePVCStorageClass` (default `""`, i.e. the
  cluster's default class) make the telemetry-gateway's sending-queue PVC match
  your storage system — `ReadWriteMany` for shared filesystems.
  See [Telemetry](docs/explanations/Telemetry.md#sending-queue-persistence-and-platform-constraints).
- Documented how to run the telemetry-gateway on OpenShift: it is the only
  component pinning `runAsUser`/`fsGroup` and both must be handed to the SCC
  with an explicit `null` — omitting the keys silently inherits the chart
  default because Helm merges maps.
  See [Telemetry](docs/explanations/Telemetry.md#openshift).
- `notificationService.db.kind`: database kind for the notification-service
  (`NOTIFICATION_DATASOURCE_DB_KIND`, required by images >= 1.3.2), default
  `postgresql`; cloudnative mode accepts only `postgresql`.
- [How to upgrade ZETA Guard](docs/how-to_guides/How_to_upgrade_ZETA_Guard.md):
  the supported upgrade path (`helm upgrade` plus the Terraform apply), what
  protects the Terraform state, and how to adopt an existing realm when the
  state was lost.
  A full reinstallation was never required — Terraform owns realm configuration only,
  users and DCR-registered clients live in the database. Every step is given as
  a plain `terraform` command.

### changed:

- updates notification-service to 1.3.2
- updates keycloak-zeta and ngx_pep to 1.3.2
- updates provisioning-processor to 1.3.2
- updates testdriver and nativedriver to 1.3.2
- updates zeta-telemetry-gateway to v0.156.0
- The Keycloak admin credentials no longer reach the Terraform state. Terraform
  no longer reads the `authserver-admin` Secret at all — the new
  `terraform/authserver/scripts/kc-admin-env.sh` fills
  `TF_VAR_keycloak_username`/`TF_VAR_keycloak_password` from it, and both are
  now `ephemeral` and required in either mode. The SMC-B identity provider
  secret moved to the provider's write-only argument; bump the new
  `smc_b_client_secret_version` to push a rotated value. **Terraform 1.11 or
  newer is required.** See
  [How to configure the authserver](docs/how-to_guides/How_to_configure_authserver.md).
- The Terraform variable `audience_scope_name` has no default any more and must
  be set in every stage tfvars. It names the only scope carrying the
  access-token claims the PEP validates, so a silent `zero:audience` fallback
  hid misconfiguration. See
  `docs/how-to_guides/How_to_configure_authserver.md`.
- `terraform/authserver/environments/demo.tfvars` now documents every accepted
  Terraform variable with its default and works as a copy-paste template.
- `enable_sekidp = true` now requires `use_kubernetes = true` and fails the plan
  otherwise — it creates a Kubernetes Secret and restarts the sekidp-fedmaster
  deployment, neither of which works without cluster access.
- updates OPA-Image to 1.19.1-static
- `values-demo.yaml` brought back in sync with `values.yaml`.
- the pre-1.3.0 flat `gematik.idTokenAudience` /
  `gematik.serviceAccountEmailAddress`
  are gone for good. Their transitional fallback in the ti-sim token renewer is
  removed (the ti-siem renewer never had one), and setting either value now
  fails the render with a pointer to `gematik.tiSim.*` / `gematik.tiSiem.*`
  instead of silently renewing a token for an empty service account. Stages
  already using the per-stream values are unaffected — the rendered CronJobs are
  unchanged.
- `gematik.tiSiem` is now also declared in `values.schema.json`.
- Logs, metrics and span attributes that serve solely security purposes are no
  longer available to Dienstherstellers.
- OPA decision logs are no longer written to console.

### fixed:

- `notificationService.<rs|fdv>.image.tag` had no effect: the documented
  per-variant tag override was ignored by the image helper (only `image.digest`
  was honored).
- `terraform import` against an existing realm aborted with `Invalid for_each
  argument` before importing anything: the two notification mapper resources
  keyed their `for_each` off `keycloak_openid_client_scope.notification_scopes`,
  and import evaluates resources absent from the state as unknown. Both now key
  off `local.notification_scope_names`; instance keys are unchanged, so an
  applied stage plans no changes.
- `make config-import` imported `keycloak_realm.pdp_realm`, an address renamed
  before 0.2.0, and its error fallback swallowed the failure — the target
  silently did nothing. It now imports `keycloak_realm.zeta_realm`, skips a
  realm
  already in the state and fails loudly otherwise.
- rendering the chart with a disabled telemetry pipeline
  (`telemetry-gateway.config.service.pipelines.<name>: null`)
  aborted with `index of untyped nil` — the OpenTelemetry-collector chart's
  deprecated-name auto-rewrite misses a nil guard. The rewrite is now off
  (`telemetry-gateway.rewriteDeprecatedComponentNames: false`); it only renames
  components we do not use, so rendered output is unchanged.
- With `use_kubernetes = false` the Kubernetes provider is no longer a provider
  requirement — `terraform init` no longer downloads it; the `kubernetes_*`
  blocks moved into the generated `sekidp-secret.tf`, which only exists in
  Kubernetes mode. In Kubernetes mode the `>= 2.38` version constraint applies
  again instead of resolving to latest.
- `authserver.provider.smcB.ocspFailClosed` had no effect: the value was
  accepted and documented, but the authserver deployment never rendered the
  corresponding env var.
- `global.noProxy`: a leading dot on the **first** entry (e.g.
  `".cluster.local,…"`, exactly what the forward-proxy guide recommends) was not
  converted to `*.` for `http.nonProxyHosts` — Java ignores `.cluster.local`, so
  Keycloak sent cluster-internal traffic through the forward proxy.

### removed

- The fixed client scopes `zero:register` and `zero:manage` and their
  authorization-server audience mapper. A `terraform apply` deletes them from
  existing realms; clients still requesting either scope must drop it.

## Release 1.3.1

### changed:

- Raise tag versions

## Release 1.3.0

### known issues:

- Database encryption and integrity for VAU: The readiness endpoint becomes
  "ready" prematurely. Under load this leads to bad keycloak instances that
  yield error 500 on most requests.
    - This is **no Problem for VSDM** and other services that don't use the VAU
      dbEnc feature.
    - **Workaround**: Set the `authserver.probes.readiness.initialDelaySeconds`
      in the kubernetes readiness Probe to a high value, so that spree integrity
      provider is ready in that time. A value like `240` should be a safe
      starting point for this.

### added:

- **ZETA Stufe 2 — OIDC mobile-client flow** (
  `authserver.config.oidcFlowEnabled`,
  default `false`): mobile clients authenticate via a federated sektoraler
  Identity Provider (SekIdP) instead of an SMC-B token exchange.
- **Notification Service** as a bundled, opt-in zeta-guard component
  (`notificationService.enabled`, default `false`) — the ZETA Stufe 2 push
  notification management and forwarding service, with its own PEP routes,
  discovery document, and database.
- Test-support subcharts for exercising the ZETA Stufe 2 flows locally
  (`push-gateway`, `sekidp`, `mailcatcher`, `nativedriver`) — not part of ZETA
  Guard, all disabled by default.
- `authserver.truststoreReload` (`enabled`, `interval`) lets the authserver pick
  up refreshed SMC-B, TPM and OCSP trust anchors while it runs, without a
  restart and without dropping requests. Needs an authserver image > 1.2.3.
- `provisioningProcessor.schedule` (`enabled`, `time`, `timezone`) keeps the
  provisioning processor resident as a native sidecar of the authserver and
  re-runs it daily. Enabled by default; needs Kubernetes >= 1.32 (OpenShift
  4.19) and a
  provisioning-processor image that supports `SCHEDULE_TIME`.
- `spree.config.realm.enabled` is now set to true at the very end in the
  bootstrap process of keycloak by terraform
- `telemetryGatewayHost` — sets the fully-qualified hostname the
  telemetry-gateway
  is reached at, for clusters where its bare service name does not resolve.
- `opa.simulation.bundle.verification` to override bundle signature
  verification for the simulation OPA instance only.
- `pepproxy.hsmTlsKeyId` / `hsmTlsCert` to configure the PEP TLS HSM key ID and
  certificate file (defaults unchanged: `tls.p256` / `tls.p256.pem`).
- `pepproxy.asl_hsm_key` — HSM-backed ASL signer key as `store:hsm:<key-id>`
  URI; replaces the file-based signer key from the `asl-identity` secret and
  drops its mount. Requires `pepproxy.hsmProxyAddr`.
- Session revocation support: `zetaGuardRevocations` cache in the Infinispan
  server config (dedicated-Infinispan deployments only — the authserver refuses
  to start
  without it), `zeta-guard-revocation-events` in the realm's `eventsListeners`
  (`terraform/authserver/events.tf`, which declares the complete list — check
  the plan
  before applying to an existing realm), and `pep_revocation_url` pointing at
  the
  authserver's in-cluster Service. That endpoint is intra-cluster only and
  cannot work
  through an ingress; with NIC it is denied on every exposed hostname.
- `authserver.provider.smcB.ocspConnectTimeoutMs` / `ocspReadTimeoutMs` /
  `ocspFailClosed` (default `false`, fail-open) for the SMC-B OCSP revocation
  check.
- `nginxIngressLbMethod` toggle for the sticky-session lb-method on the minion
  ingress.
- `cloudnativePg.enablePDB` and `cloudnativePg.storage.pvcTemplate` to
  parameterize the CNPG PDB and storage class.
- `cloudnativePg` config surface for `imagePullPolicy`, `affinity`,
  `monitoring`, `pooler`, and `backup` (pooler and backup disabled by default).
- `networkPolicy.dns` — make the DNS egress peer of the egress NetworkPolicies
  configurable (`namespaceSelector`, `podSelector`, `ports`, or a raw `to:`
  override). Defaults to the upstream `kube-system` / `k8s-app: kube-dns` /
  port 53 peer, so existing deployments are unchanged. For OpenShift, set the
  `openshift-dns` selector (`dns.operator.openshift.io/daemonset-dns: default`)
  and port 5353 — DNS runs in the `openshift-dns` namespace and OVN-Kubernetes
  evaluates egress post-DNAT, so the destination pod port is 5353, not 53.
- `pepproxy.nginxConf.proxyLocations` — structured, schema-validated
  configuration of the resource-server proxy locations. Each entry generates an
  http-level `upstream` block with connection keepalive, an exact + prefix
  location pair, and always includes `proxy_headers.conf`; supports
  `websocket`, `bypassAsl`, `keepalive`, and tpl-rendered `extraConfig`.
  Replaces the raw `locations` string, which is now **deprecated** and
  scheduled for removal; setting both at once fails the render (they are
  mutually exclusive — migrate entirely, do not mix).
- Dedicated `zeta-guard-ws-minion` Ingress, derived from `proxyLocations`
  entries with `websocket: true`. The NIC `websocket-services` annotation moves
  to this minion so only WebSocket paths get `Connection: upgrade` handling —
  all other locations regain NIC→PEP upstream keepalive (a blanket annotation
  forced `Connection: close` per request and exhausted NIC ephemeral ports
  under load).
- Stable `nginx-ingress-metrics` Service in front of the NIC's Prometheus
  exporter; the telemetry-gateway now scrapes NIC metrics into the
  Dienst-Hersteller stream.
- Expose additional CloudNativePG options: `cloudnativePg.extraParameters` (
  arbitrary
  reloadable Postgres settings), `sharedPreloadLibraries`,
  `storage.storageClass`
  shortcut, and optional dedicated `walStorage` volume
- Specific information from the policy engine's decision logs will be extracted
  into OpenTelemetry attributes for further processing.
- Added counter metrics for ZETA client requests.
- New config options to configure nginx worker processes in pep.
  The defaults are the previous values.

  | value                       | description                                                                   | default |
  |-----------------------------|-------------------------------------------------------------------------------|---------|
  | pepproxy.workerProcesses    | Number of worker processes; "auto"=cpu count                                  | auto    |
  | pepproxy.workerConnections  | Max. number of connections per worker                                         | 16384   |
  | pepproxy.workerRlimitNofile | Max. number of open files, per worker. Should be at least 2*workerConnections | 40960   |

- Support for serving the OPA policy bundle from an operator-hosted private
  registry whose TLS certificate is issued by an internal CA. Note the
  full-CA-bundle
  requirement in
  [How to Use a Custom OCI Registry](docs/how-to_guides/How_to_use_a_custom_OCI_registry.md).
- `opa.bundleHealthCheck` (default `false`) — surfaces a failed OPA bundle
  download
  as `NotReady` via the readiness probe. See
  [the OPA reference](docs/reference/OPA.md).
- Various client-ip and forward headers are now stripped by default at NIC, and
  externalTrafficPolicy now defaults to `Local`, to preserve client IPs.
    - NIC is now a DaemonSet, so all nodes continue to accept traffic, and don't
      request cpu resources anymore
- `opa.rolloutRestart` — optional CronJob that periodically restarts the OPA
  Deployment via `kubectl rollout restart` (default: disabled). Runs on a
  configurable `schedule` (fixed `Europe/Berlin` timezone), reusing
  `provisioningProcessor.image` rather than a separate tooling image. The
  chart creates its own ServiceAccount + minimal RBAC (`get`/`patch` on the
  `opa` Deployment only) unless `opa.rolloutRestart.serviceAccountName` is
  set to an externally pre-provisioned ServiceAccount.
- `keycloak-db.enabled` (default `false`) — opt-in alternative provisioning
  path for the `keycloak-db` CNPG cluster via the vendored upstream
  [cloudnative-pg/cluster](https://github.com/cloudnative-pg/charts/blob/main/charts/cluster/README.md)
  chart, instead of the hand-rolled `Cluster` template. Mutually exclusive
  with the existing `cloudnativePg.*` path (which stays the default). See
  [How to manage authserver DB](docs/how-to_guides/How_to_manage_authserver_DB.md).

### changed:

- The chart now declares `kubeVersion: ">=1.32.0-0"`, the supported platform
  baseline
  sidecar init container used by `provisioningProcessor.schedule`.
- The `filter/ti_siem` whitelist now forwards the new security event
  `authn_client_deleted` to TI SIEM.
- Ingresses are split per route, since NIC applies `lb-method`, `ssl-services`
  and
  `location-snippets` per minion: `zeta-guard-pep` (`/`, renamed from
  `zeta-guard-minion`), `zeta-guard-auth` (`/auth`, new) and — with
  `authserver.adminHostname` — `zeta-guard-admin-auth` (`/auth` on that
  hostname, renamed
  from `zeta-guard-admin-minion`). `lb-method` on `/auth` is **required**, not
  tuning:
  nonces are kept per node, so with it off and more than one authserver replica,
  token
  exchange fails with `Invalid nonce value` about half the time.
- `zeta-guard-admin-auth` gained the `ssl-services` annotation it was missing (
  it routes
  to the authserver's `https` port when TLS is enabled).
- with `authserver.adminHostname` set, `/auth/admin` is denied with `403` on the
  public hostname. The `zeta-guard-pep` minion routes that one path to the PEP,
  which denies it, so the block needs nothing but plain Ingress path routing and
  holds for **any** ingress controller — overlapping prefixes resolve
  longest-match-first.
- with `authserver.adminHostname` set, `/auth/realms/master` is now denied with
  `403` on the public hostname alongside `/auth/admin` — the `master` realm
  carries the admin token endpoint (`admin-cli`, direct grant) and serves no
  ZETA
  traffic. Terraform and CI already reach it via the admin hostname; the
  `zeta-guard` realm is unaffected. The authserver's Terraform configuration now
  also pins the master realm's `frontendUrl` to the admin hostname, so the Admin
  Console's login redirect stays off the blocked path — without it the browser
  login would break. New tfvar `master_realm_frontend_url` overrides the derived
  value.
  See [How to configure the authserver](docs/how-to_guides/How_to_configure_authserver.md).
- NIC subchart install is now gated by `nginx-ingress.enabled` (was
  `nginxIngressEnabled`); annotations still gated by `nginxIngressEnabled`.
- Only logs and metrics from resource servers are exported to TI SIM.
- Only spans from resource servers and HTTP server spans from the ZETA guard
  HTTP proxy are exported to TI SIM.
- All logs and spans with a service name starting with "rs." are recognized as
  coming from a resource server.
- Only logs, metrics and spans about specific security events from ZETA guard
  are exported to TI SIEM:
    - Metrics and spans about detected attacks
    - HTTP server spans received by authorization server and HTTP proxy
    - HTTP client spans that trigger policy decisions
- Every log, metric, and span now has the resource attribute `service.version`
  with the chart version as value.
- Configured sending queue, retry behavior and timeout of telemetry exporter
  `otlp_grpc/ti_sim`.
- PEP nginx: `reuseport` on all listeners (per-worker accept queues),
  widened `net.ipv4.ip_local_port_range` via pod sysctl and raised
  `worker_rlimit_nofile`
  to optimize connection handling
- NIC ConfigMap defaults: upstream `keepalive`, `keepalive-requests: "10000"`,
  `worker-connections`, and `worker-rlimit-nofile` — prevents ephemeral-port
  exhaustion (TIME_WAIT churn) on NIC→backend connections under load.
- Resource baselines sized for the 300 rps performance target: authserver
  memory limit 6Gi, PEP 3 CPU / 2Gi requests, CNPG 2 CPU / 2Gi requests
  (3Gi limit), `sharedBuffers: 512MB`, `maxConnections: 250`, and
  `wal_compression: on` (≈3× WAL volume reduction, fewer forced checkpoints).
- The following security events are reported to TI-SIEM:
    - client registrations
    - token exchanges
- Renamed TI-SIM-related values, Secret and CronJob.
    - Replaced value `gematik.idTokenAudience` with
      `gematik.tiSim.idTokenAudience`.
    - Replaced value `gematik.serviceAccountEmailAddress` with
      `gematik.tiSim.serviceAccountEmailAddress`.
- Added separate values, Secret, CronJob, OTLP exporter, etc. for TI-SIEM.
- Any OPA status update log containing error codes will have severity 'error'
  set.
- Any log from ZETA guard with severity 'error' or 'fatal' is exported to
  TI-SIM.
- Repaired counter metric of detected attacks.
- Every log, metric and span passing through the telemetry-gateway receives the
  attribute `server.address` if missing.
- Updated OpenTelemetry collector to version 0.155.0
- Configured telemetry exporters with persistent storage for sending queues.
- updates OPA-Image to 1.19.0-static
- updates PostgreSQL-Image to postgresql:17.11-standard-trixie

### fixed:

- with `telemetryGatewayEnabled: false`, OPA logged `status update failed, server
  replied with HTTP 403 Forbidden` once per bundle poll: an empty
  `status.service` is silently defaulted by OPA to the first configured
  service — in bundle mode the policy registry, which rejects the status POST.
  `status` and
  `decision_logs` are now rendered only with a sink, never with an empty
  `service`. Policy decisions were never affected.
- with `authserver.adminHostname` set, the Keycloak admin console was
  unreachable: `--hostname-admin` was passed without the `/auth` context path,
  so Keycloak served the console at `/auth/admin/` but redirected to `/admin/` —
  a path neither Keycloak nor the admin Ingress answers. Both hostname flags now
  carry `/auth`. Discovery and the token `iss` are unchanged.
- secure Keycloak admin passwords (containing spaces, `&`, `$`, `+`, `"` or
  backticks) now work in the authserver config
- telemetry-gateway crash-looped on fresh namespaces until the first
  token-renewer CronJob run: the `ti-siem-token` and `ti-sim-token` Secrets now
  always render `data.token` — a placeholder on first install, the live value
  carried forward via `lookup` afterwards — so the pod starts immediately and
  upgrades never drop the renewed tokens. On the first upgrade from the
  pre-split chart, the legacy `gematik-oidc-token` Secret seeds both new
  Secrets so exports keep working until the renewers run.
- cert-manager first-issuance deadlock on fresh namespaces: the chart now
  creates an explicit `Certificate` with
  `cert-manager.io/issue-temporary-certificate`, so the NIC can serve a
  temporary certificate while the real one is being issued (ingress-shim does
  not propagate that annotation, and the ACME HTTP-01 solver could never be
  reached through a TLS-less ingress).

  **Upgrade note for existing namespaces:** previous releases let ingress-shim
  create the `zeta-guard-tls` (and `zeta-guard-admin-tls`) Certificates from
  Ingress annotations, and helm refuses to manage such pre-existing objects
  (`invalid ownership metadata`). The chart handles this automatically: while
  a foreign Certificate exists it is skipped from the release (the existing
  object keeps serving and renewing TLS), and a one-shot
  `post-install`/`post-upgrade` hook Job adopts it into the release —
  including removing the stale `ownerReference`, without which ingress-shim
  would garbage-collect the object once the Ingress annotations are gone. The
  **next** helm operation then renders and manages the Certificate normally
  (adoption is metadata-only: the TLS Secret is untouched and no certificate
  is reissued). Should that operation report a server-side-apply field
  conflict (only possible if the old Certificate's spec drifted from the
  chart values), run it once with `helm upgrade --force-conflicts`.

  When installing with `--no-hooks`, perform the adoption manually before
  upgrading (repeat for `zeta-guard-admin-tls` if present):

  ```sh
  kubectl -n <ns> patch certificate zeta-guard-tls --type=json \
    -p='[{"op":"remove","path":"/metadata/ownerReferences"}]'
  kubectl -n <ns> annotate certificate zeta-guard-tls \
    meta.helm.sh/release-name=<release> meta.helm.sh/release-namespace=<ns>
  kubectl -n <ns> label certificate zeta-guard-tls app.kubernetes.io/managed-by=Helm
  ```
- non-constrained tls 1.3 ciphers (accepts only
  `TLS_AES_256_GCM_SHA384:TLS_AES_128_GCM_SHA256`
  instead of all defaults) and GS-A_5322 compliance (disable
  `ssl_session_tickets`
  because we can't guarantee compliant STEK, and enable shared session cache)

### removed

- all cpu limits in the chart defaults. They lead to issues with dropped
  connections
  during the time processes get “frozen” on quota exhaustion, and other knock-on
  effects.
- dead values `opa.workloadIdentityFederation.sts.{audience,tokenUrl,iamUrl,scope}` and
  `…gar.host` from schema/examples — never read by any template; the schema now rejects
  unknown `sts` keys.

## Release 1.2.8

### changed:

- updates PostgreSQL-Image to postgresql:17.12-standard-trixie

## Release 1.2.7

### fixed:

- bumped pep and nginx-ingress controller image to `1.2.3` to include ASL
  hardening against HTTP request smuggling and updated nginx/nginx-ingress base
  images (NIC 5.8.0, matching the nginx-ingress chart 2.9.0).
- bumped authserver version to `1.2.5` to include the OpenJDK 21.0.13.1 security
  update (CVE-2026-114938).
- bumped keychain-generator image to `1.3.0-1`, rebuilt on the current JDK base
  image because of CVE-2026-114938.

### changed:

- updates nginx-ingress chart to 2.9.0 (NIC 5.8.0)

## Release 1.2.6

### fixed:

- bumped pep version to `1.2.2` to include important security hotfix.

## Release 1.2.5

### fixed:

- bumped authserver version to 1.2.4 to include important security hotfix.

## Release 1.2.4

### fixed:

- bumped pep version to include important security hotfix. (with thanks to
  Machine Spirits UG)

## Release 1.2.3

### added:

- New value `provisioningProcessor.provisioningContainerCaConfigMapRef` — a
  ConfigMap alternative to `provisioningContainerCaSecretRef` for the
  provisioning container registry CA (e.g. the CA bundle generated by
  OpenShift's custom PKI mechanism, which is published as a ConfigMap). Mutually
  exclusive with the Secret reference; the Secret takes precedence if both are
  set.
- New values `provisioningProcessor.extraEnv`,
  `provisioningProcessor.extraVolumes`
  and `provisioningProcessor.extraVolumeMounts` on the provisioning processor
  init container, letting operators mount the registry CA (or other material)
  from any source — Secret, ConfigMap, projected volume, CSI, etc.
- New value `provisioningProcessor.registryCredentialsSecretRef` — references an
  existing Secret (e.g. created from a SealedSecret) holding a username and
  token, wiring `PROVISIONING_CONTAINER_REGISTRY_USERNAME` /
  `PROVISIONING_CONTAINER_REGISTRY_TOKEN` into the init container so the
  provisioning container can be pulled from registries that do not allow
  anonymous access. Configurable key names via `usernameKey`/`tokenKey`
  (defaults `username`/`token`).

### changed:

- updates OPA-Image to 1.18.2-static

### fixed:

- `opa-token-renewer-cronjob` annotated the wrong Secret (`gematik-oidc-token`)
  with its `last-updated` timestamp instead of the Secret it actually patches
  (`opa-gcp-token`). With `set -euo pipefail` this aborted the run when
  `gematik-oidc-token` did not exist (e.g. `gematikConnectionEnabled: false`),
  marking the CronJob as failed even though the GAR token had been written
  successfully.

## Release 1.2.2

### changed:

- VAU related bugfixes
- fixed: Now enforcing client and dpop key binding in smc-b token

## Release 1.2.1

### changed:

- Update authserver to 1.2.2 with an important VAU related bugfix
  (Note: The authserver version is not a typo. In the 3rd digit release versions
  of the individual components of the helm chart may differ from the helm chart
  version.)
- OTEL config for pep (+spanmetrics). It now emits OTLP logs, traces, and
  metrics (in addition to nginx-otel defaults)
- New value `issuer` — emits the namespace-scoped `cert-manager.io/issuer`
  annotation on the master Ingress resources instead of
  `cert-manager.io/cluster-issuer`. Takes precedence over `clusterIssuer` when
  set. Lets operators who are not permitted to deploy cluster-scoped
  `ClusterIssuer` resources (governance/security policy) use a namespace-scoped
  cert-manager `Issuer`. Default `""` keeps the existing ClusterIssuer behavior.
- Updated OpenTelemetry collector to version 0.154.0 and added spanmetrics
  connector
- Updated metric `attack.detection.count` to count attack spans from all
  sources, instead of attack logs from only the authorization server

## Release 1.2.0

### migration:

- **Keycloak version bumps require a deployment cutover.** Plain`helm upgrade`
  hangs when the new Keycloak version ships a different JGroups protocol
  version; mixed-version pods can't form a cluster. Liquibase migrations and
  Infinispan cache serialization can also clash across minor versions. Run one
  of the following before/during the upgrade:

  ```sh
  kubectl -n <namespace> delete deployment authserver   # then helm upgrade as usual
  # OR
  helm upgrade --force ...                              # delete + recreate as part of the upgrade
  ```

  Not needed for deploys that don't change the Keycloak image tag (config
  tweaks, label changes, resource bumps).

  NOTE: Once installations are in production this kind of update will be
  avoided / flanked
  with measurements supporting availability.

### added:

- Added `include proxy_headers.conf;` to each `pep on;` location using
  `proxy_pass` in PEP
- New value `authserver.hsm.tokenSigning.failClosed` (default: `true`) — when
  HSM token signing is enabled, refuse software-key fallback if HSM is
  unreachable.
- configuration for application level db encryption (only for VAU based
  applications)
- New values `pepproxy.wellKnownResourceSuffix` (default: `/pep/`) and
  `authserver.wellKnownAuthServerPath` (default: `/`) make the path components
  of the `/.well-known/oauth-protected-resource` document configurable.
- Forward proxy support for all ZETA Guard components
    - Env vars set in all affected pods: `HTTP_PROXY`, `http_proxy`,
      `HTTPS_PROXY`, `https_proxy`, `NO_PROXY`, `no_proxy`, `ALL_PROXY`,
      `all_proxy`.
    - PEP (nginx): proxy vars propagated to worker processes via `env`
      directives in `nginx.conf`, picked up by the `reqwest` HTTP client at
      worker init.
- Enabled SIEM telemetry delivery to gematik by default
- Enabled metrics delivery to gematik
- Filter telemetry sent to gematik (incl. SIEM).
    - Drop all logs except logs about authorization server, HTTP proxy, policy
      engine, and resource server.
    - Drop all metrics about zeta-guard components.
    - Drop all spans except for HTTP server spans about requests to public
      endpoints of authorization server, HTTP proxy, policy engine, and resource
      server.

### changed:

- Scope name validation in the Terraform authserver config (`pdp_scopes` and
  `audience_scope_name`) now allows periods (`.`).
- Updated OpenTelemetry collector to version 0.153.0.
- The terraform config step now removes all RSA key providers from the
  `zeta-guard` realm.
  Only ECC keys (ES256 / P-256) remain in the JWKS endpoint
  (`/auth/realms/zeta-guard/protocol/openid-connect/certs`). RSA keys that
  Keycloak creates automatically on realm initialization (e.g.
  `rsa-enc-generated`) are deleted unconditionally as part of every Terraform
  run.
- Copy existing OpenTelemetry attributes to `client.address`,
  `http.request.method`, `http.response.status_code`, `user_agent.original` und
  `server.address`. This is a workaround to fulfill A_27725 required until PEP
  adheres to OpenTelemetry semantic conventions 1.41.
- some APIs of the authserver now conform with gemSpec_ZETA 1.3.0 better but
  break compatibility with the client SDK 1.0.x . This affects OCSP for SMC-Bs
  audiences and some expected token content among other things (See
  keycloak-zeta release notes for more info)

### removed:

- `authserver.provider.smcB.opa.enabled`, `…opa.failClosed`, and chart-root
  `opa.enabled` — OPA enforcement is now mandatory and always fail-closed.
  **Migration**: stale toggle values in override files are silently ignored
  after upgrade — OPA will start unconditionally and return
  `503 temporarily_unavailable` when unreachable. Remove the keys from values to
  avoid confusion.

### known issues:

- TLS termination directly at the authserver and PEP does not yet fully conform
  to the spec. Therefore, this feature is *NOT PRODUCTION READY* yet.
  Termination at the ingress controller works as specified and is production
  ready.
- The authserver returns incorrect HTTP status codes for some denied tokens
  (some even return 500). These cases have been investigated, and no negative
  security implications have been identified. Some fixes for these issues depend
  on upstream pull requests.
- Expired clients are not automatically deleted yet. Additionally, clients are
  not removed when the maximum client limit per Telematik ID is reached.
- Request processing by the authserver may be slow under load. Remediation
  appears to be possible with a more powerful database (more memory, CPU, and
  connections).
- OCSP during token exchange does not yet support revoked issuer CAs and does
  not enforce the same TSP for the OCSP signer and the certificate issuer.
- Token signature keys do not yet support automatic rotation.
- Some PEP response codes for denied requests do not match the specification.
- Impossible/no travel is detected (and denied), but sessions are not
  invalidated.
- Telemetry delivery to gematik has some limitations regarding the exact fields
  that are delivered. Delivery from the resource server is passed on correctly,
  however.
- Some security KPIs are missing.
- Caching, ETags, etc., do not work yet.
- Rate limiting can be configured and works. However, communication to the
  client via headers does not work yet.

## Release 1.0.1

### added:

- configuration for application level db encryption (only for VAU based
  applications)

### changed:

- When using ASL `pepproxy.nginxConf.locations` are now by default not public
  anymore (nginx directive `deny all;`). This makes misconfiguration harder. In
  case there are locations that should be reachable without using ASL, you will
  now need to add `satisfy all; allow all;` to that location for it to be
  reachable. Make sure this is permitted by your spec.
- session affinity is cookie-based now (zeta-route), instead of relying on
  x-forwarded-for header from downstream

### removed

- `zeta-guard.sessionAffinity`, it is always enabled now (NIC)

## Release 1.0.0

### added:

- Egress NetworkPolicies (`networkPolicy.enabled`, default: `false`). When
  enabled, each ZETA
  Guard pod gets a `NetworkPolicy` (egress-only) that restricts outbound traffic
  to explicitly configured IP blocks.
- hsmsim: Allow mounting certs from secret, remove persistent mode (unused)
- ingress: Add `zeta-guard.nginxIngressHsm`. If true (and
  `zeta-guard.nginxIngressEnabled`),
  don't define `tls` on master ingress. This allows to use the ossl_hsm provider
  (controller image `ngx_pep/nginx-ingress` contains it), and inject custom TLS
  configuration.
- Keycloak Admin REST API protection via a dedicated admin hostname
  (`authserver.adminHostname`). When set:
    - The NGINX PEP proxy blocks `GET /auth/admin/*` on the main hostname with
      `403 Forbidden`, without any ingress-controller-specific annotations.
      Works with F5 NIC, standard nginx-ingress, OpenShift Routes, GKE Ingress,
      and others.
    - A separate `zeta-guard-admin` (master) + `zeta-guard-admin-minion` Ingress
      pair is created for the admin hostname, routing `/auth` directly to the
      authserver (no PEP token required).
        - The `/auth` path entry is removed from the main-hostname minion
          ingress;
          `/auth` reaches the PEP proxy via the existing `/` catch-all.
        - Keycloak's `--hostname-admin` flag is set automatically, keeping the
          Admin
          Console reachable exclusively via the admin hostname.
- New Terraform variable `audience` (default `""`). When non-empty, overrides
  the audience value embedded in access tokens by the audience mapper. Required
  when
  `keycloak_url` points to a separate admin hostname (so the audience stays tied
  to the main public hostname, not the admin hostname).
- `zeta-guard.pepproxy.nginxConf.poppValidity` to configure PoPP validity (fixed
  duration since iat or "quarter" mode — valid within current quarter)
- New value `provisioningProcessor.provisioningContainerCaSecretRef` to provide
  the CA certificate of the provisioning container registry as a Kubernetes
  Secret reference (mounted as a file). This avoids the kernel `ARG_MAX` limit
  that can be hit when passing large certificate chains as environment
  variables.
- New value `provisioningProcessor.provisioningContainer` to configure a custom
  registry mirror for the provisioning data image.
- New Terraform variable `audience_scope_name` (default `"zero:audience"`) to
  allow renaming the audience scope for environments that use a different scope
  naming convention. Set in the stage tfvars file:
  ```hcl
  audience_scope_name = "custom:audience"
  ```
- Dedicated ServiceAccount (`automountServiceAccountToken: false`) for
  authserver, PEP-Proxy, infinispan-external, exauthsim, test-driver, and
  tiger-proxy
- PodDisruptionBudget (disabled by default) for authserver,
  infinispan-external, exauthsim, test-driver, and tiger-proxy
- Configurable pod and container security contexts for all workloads; defaults
  include `seccompProfile: RuntimeDefault` and least-privilege container
  settings
- Configurable resources for authserver keycloak-build init container
  (`authserver.initContainer.resources`)
- Configurable probe thresholds for authserver liveness, readiness, and startup
  probes (`authserver.probes`)
- Configurable CloudNativePG database connection (`cloudnativeDbUrl`,
  `cloudnativeDbSecretName`, `cloudnativeDbSchema`)
- Configurable container security context for HSM-Sim and authserver HSM
- HSM-backed JWT token signing (`authserver.hsm.tokenSigning.enabled/keyId`) —
  access, ID, and refresh tokens signed with ES256 via HSM
- Terraform automation for HSM KeyProvider registration and software signing key
  cleanup. New tfvars to enable and configure HSM-backed token signing
- HSM status displayed in Helm NOTES output (hsm, hsm-tls, hsm-token-sign)
- Values schema (`values.schema.json`) extended with reusable `$defs` for
  `K8sServiceAccount`, `K8sPodDisruptionBudget`, and `K8sPodSecurityContext`
- Rename value of audience claim used in generateIdToken renamed from
  `zeta-guard.gematik.clientId` to `zeta-guard.gematik.IdTokenAudience`
- The Authserver (Keycloak) will export its logs to telemetry-gateway
- PDP (OPA) will export its decision logs and status updates to
  telemetry-gateway
- OPA simulation will export its decision logs and status updates to
  telemetry-gateway
- PEP (nginx) will export its logs to telemetry-gateway

### changed:

- Authserver container resources moved from `authserver.resources` to
  `authserver.container.resources`
- Removed erroneous pod-level `resources` blocks in authserver and PEP-Proxy
  deployments (were rendered twice)
- Authserver KC_DB_URL in cloudnative mode is no longer hardcoded
- Infinispan-external: image and container security context are now configurable
  (previously hardcoded)
- Tiger-proxy nginx sidecar: image template aligned with popp-mocks (supports
  optional registry prefix), `imagePullPolicy` added
- opa image is now configurable in the same way as all the other images
- `main.tf` and `providers.tf` are now generated dynamically from templates
  and gitignored; the backend block and Kubernetes provider are selected based
  on `use_kubernetes`. When `use_kubernetes = false`, neither the
  `hashicorp/kubernetes` required provider nor the `provider "kubernetes"`
  block are emitted, so Terraform no longer requires the Kubernetes provider
  in local/non-cluster mode.
- Updated OpenTelemetry collector to version 0.151.0.
- Authserver (Keycloak) will export traces as intended
- PDP (OPA) will export traces regardless of policy source
- Ingress TLS hardened to ECDSA-only: cert-manager now issues ECDSA P-256
  certificates for the master ingress (`cert-manager.io/private-key-algorithm:
  ECDSA`, `private-key-size: 256`); RSA cipher suites removed from
  `ssl-ciphers` and `@SECLEVEL=3` enforced; `brainpoolP512r1` added to
  `ssl-ecdh-curve`
- New value `nginx-ingress.controller.pod.annotations.config-rev` to force a
  NIC pod restart on TLS/HSM config changes (see
  `docs/how-to_guides/How_to_configure_Ingress.md`).

## Release 0.5.3

### changed:

- authserver 0.5.1
- hsm_sim 0.5.0

## Release 0.5.2

### added:

- authserver hsm support (TLS)
- upgrade cert-manager v1.20.1
- hsm_sim 0.5.0 disabled by default

## Release 0.5.1

### added:

- pep hsm support (TLS)

## Release 0.5.0

### added:

- Description and examples for more or less all values in
  `charts/zeta-guard/values.schema.json`
- Support configuration of OCSP stapling for ASL
- Option to enable or disable no-travel enforcement
- Option to deploy hsm proxy simulator for the test setup
- Provisioning Processor (run in sidecars) that downloads the provisioning
  container from gematik and derives the trust anchors from it.
- Terraform configuration now supports Kubernetes and local operating modes. Set
  `use_kubernetes = true` (default) to store state in a K8s Secret and fetch
  credentials from the cluster, or `use_kubernetes = false` to use a local state
  file and explicit credentials.
  See [How to configure authserver](docs/how-to_guides/How_to_configure_authserver.md).
- Terraform variable validations for `keycloak_namespace`, `keycloak_url`,
  `pdp_scopes`, and a cross-variable check that credentials are provided in
  local mode

### changed:

- Replaced OpenShift Route (`openshiftRoute`) with Ingress-based TLS support (
  `openshiftIngress`). The custom `openshift-route.yaml` template has been
  removed. Migrate from `openshiftRoute.enabled` / `openshiftRoute.host` /
  `openshiftRoute.issuer` to `openshiftIngress.enabled` +
  `openshiftIngress.certName`. This works with OpenShift's Ingress-to-Route
  controller and creates edge-terminated routes with TLS redirect.
- Testdriver ingress is now configurable: added `ingressEnabled`,
  `nginxIngressEnabled`, and `openshiftIngress` toggles to the testdriver
  subchart.
- Fixed configuration of telemetry-collector in `local-test/values.local.yaml`.
- Fixed erroneous TLS configuration for telemetry-gateway.
- You can now provide your own secrets to the zeta-guard sub chart instead of
  having them created.
- Make it optional for the chart to deploy secrets. It's now possible to
  reference existing secrets.
- `managePolicies.sh` now uses the Keycloak REST API (`curl`+`jq`) instead of
  `kubectl exec` + `kcadm.sh` into the Keycloak pod. No Java or Keycloak CLI
  installation required.
- `main.tf` is now generated dynamically from templates and gitignored; the
  backend block is selected based on `use_kubernetes`
- Keycloak admin username and password are resolved dynamically in both the
  Terraform provider and the policy management script
- `keycloak_password` and `keycloak_username` are now both marked `sensitive` in
  Terraform variables
- Keycloak provider version constraint updated to `>= 5.7.0`
- Updated OpenTelemetry collector to version 0.149.0.

## Release 0.4.1

### added:

- Configurable authserver DB connection pool and HTTP thread pool
- Configurable resource limits and requests

### changed:

- Updated OPA and NGINX-Ingress

### removed:

- Removed log-collector component

## Release 0.4.0

### added:

- Support for container image digests in compound `image` values
- Support for custom affinities, labels, pod annotations, and tolerances
- Support for individual security context per pod
- Support for OpenShift compatibility
- OPA simulation support
- Enabled telemetry delivery to gematik by default
- Configurable replica counts
- PEP sticky sessions for multi-replica deployments
- Support for external Infinispan

### changed:

- `GENESIS_HASH` and `SMCB_HASHING_PEPPER` are now provided exclusively via
  Kubernetes Secrets and are no longer configured directly in the template file.
  These values must be present in the respective values.yaml during the initial
  deployment; for upgrades, existing Secrets are retained.
- For external database configurations, both the Keycloak database username and
  password are now expected as keys within the same Kubernetes Secret (
  `authserverDb.kcDbSecretName`).
- Charts have been tested with RedHats local OpenShift testplatform, CodeReady
  Containers (CRC) with standard pod security `restricted-v2`.
- It is now possible to set the `securityContext` on a per-pod basis via Helm
  values.
- Support for lists of image pull secrets and aligned values with Kubernetes
  syntax
- Database modes: only `cloudnative` (CloudNativePG) and `external` are
  supported. Use a single cluster-wide CloudNativePG operator.
- `opa.image` is now a string value instead of a compound value.
- Container images of CronJobs and nginx-prometheus-exporter are now
  configurable.
- Aligned values for image pull policies with Kubernetes syntax.
- Updated OpenTelemetry collector to version 0.147.0.
- Updated OpenPolicyAgent to version 1.14.0-static.
- **BREAKING CHANGE** Pod selectors now use Kubernetes' well-known labels
- Configurable smc-b keystore
- The chart's Ingresses have become optional, and you can configure their
  annotations.
- `nginx-ingress.enabled` has been replaced by `nginxIngressEnabled`.
- k8sattributes processor deactivated for log-collector and telemetry-gateway
- Restricted log collection to OPA pods and containers.

### removed:

- Support for Bitnami PostgreSQL subchart removed.
- Support for Zalando Postgres Operator removed (`databaseMode: operator` no
  longer available).
- Unused value `global.registry`
- Labels containing container image tags

## Release 0.3.2

### changed

- authserver-version

## Release 0.3.1

### added

- websocket support

## Release 0.3.0

### added:

- added support for Postgres operator by documentation and makefile; also in
  local test setup
- telemetry-gateway can redact known kinds of secrets and personal information
  from logs, metrics, and traces
- Mergeable Ingress (F5 NIC: master + minions)

### changed:

- Helm 4 required; Kubernetes >= 1.25;
- TLS defaults hardened (protocols, ciphers, HSTS)
- **BREAKING CHANGE**. We changed the ingress to F5 nginx-ingress NIC
  mergeable (master + minions).
  If you were using the original community ingress-nginx from the ZETA umbrella
  chart,
  delete the cluster-scoped IngressClass and ValidatingWebhookConfiguration, and
  remove the
  associated Deployment/Services/Lease in your target namespace before deploying
  the new
  version. For example (replace NAMESPACE and STAGE):
  ```shell
  # cluster-scoped admission webhook (community ingress-nginx)
  kubectl delete validatingwebhookconfiguration zeta-testenv-STAGE-ingress-nginx-admission --ignore-not-found

  # namespaced community controller objects
  kubectl -n NAMESPACE delete deploy zeta-testenv-STAGE-ingress-nginx-controller --ignore-not-found
  kubectl -n NAMESPACE delete svc zeta-testenv-STAGE-ingress-nginx-controller --ignore-not-found
  kubectl -n NAMESPACE delete svc zeta-testenv-STAGE-ingress-nginx-controller-admission --ignore-not-found
  kubectl -n NAMESPACE delete lease zeta-testenv-STAGE-ingress-nginx-leader --ignore-not-found

  # cluster-scoped IngressClass used by the old controller
  kubectl delete ingressclass nginx-STAGE --ignore-not-found
  ```
  If Helm fails with lease ownership/validation errors during upgrade:
    - Adopt the existing Lease into the release:
      ```shell
      kubectl -n NAMESPACE annotate lease zeta-testenv-STAGE-nginx-ingress-leader-election meta.helm.sh/release-name=zeta-testenv-STAGE --overwrite
      kubectl -n NAMESPACE annotate lease zeta-testenv-STAGE-nginx-ingress-leader-election meta.helm.sh/release-namespace=NAMESPACE --overwrite
      kubectl -n NAMESPACE label lease zeta-testenv-STAGE-nginx-ingress-leader-election app.kubernetes.io/managed-by=Helm --overwrite
      ```
    - Or delete the Lease and redeploy:
      ```shell
      kubectl -n NAMESPACE delete lease zeta-testenv-STAGE-nginx-ingress-leader-election
      ```

  Notes:
    - Stray community ingress-nginx ValidatingWebhookConfigurations from other
      environments can block Ingress
      applies cluster-wide if their admission Service has no endpoints. Remove
      unused
      `*-ingress-nginx-admission` webhooks (or temporarily set
      `failurePolicy: Ignore`) before deploying.
    - hardened security context for all components

## Release 0.2.8

### changed:

- authserver and testdriver/exauthsim now have separate keystores/truststores.
  This chart now includes an RU based truststore for the authserver. For the
  testdriver/exauthsim you still need to bring your own cert&key.
- The values for the SMCB keystore have changed slightly. Now they are
  `smcb_keystore.keystore` and `smcb_keystore.password` with the same semantics.
  No changes are needed when using the makefile for the test setup.

## Release 0.2.7

### added:

- ability to configure external DBs. See helm values authserverDb.* in
  zeta-guard subchart
- improvements for better compliance with some kubernetes security policies

### changed:

- Makefile: streamlined stage/namespace/values selection; safer templating;
  clearer help
- Enforce admin-password of Authserver on initial deployment

## Release 0.2.6

### added:

- config for ASL test mode
- improved Betriebsdatenlieferung

### changed:

- updated versions of several subcomponents

## Release 0.2.5

### changed:

- fix missing opa service account
- fix popp token config

## Release 0.2.4

### added:

- missing file(s) for local deployments

### changed:

- minor doc improvements
- updated individual components to their newes versions
- functional userdata and clientdata headers (beware clientdata schema is still
  subject to change)

## Release 0.2.0

### added:

- bundling functionality of milestone 2 incl client registration, smcb token
  exchange
- public release of test setup

## Release 0.1.3

### added:

- Helm chart for the prototype of ZETA Guard added
