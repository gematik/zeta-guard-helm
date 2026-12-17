{{- /* vim: set ft=helm: */ -}}
{{- define "zeta-guard.pep-nginx-conf" -}}
include main_modules.conf;
include main_common.conf;

worker_processes {{ $.Values.pepproxy.workerProcesses }};
worker_rlimit_nofile {{ $.Values.pepproxy.workerRlimitNofile }};

{{- with .Values.pepproxy.nginxConf }}
{{- /* deprecated raw `locations` and `proxyLocations` are mutually exclusive:
     mixing them breaks invariants both rely on (e.g. the derived WebSocket
     minion assumes proxyLocations describes ALL WebSocket paths, and duplicate
     location prefixes fail nginx startup). Migrate raw locations entirely. */}}
{{- if and .proxyLocations (ne (trim (default "" .locations)) "") }}
{{- fail "pepproxy.nginxConf: `locations` and `proxyLocations` are mutually exclusive — migrate the remaining raw `locations` to `proxyLocations` (raw `locations` is deprecated and scheduled for removal)" }}
{{- end }}

{{- if $.Values.pepproxyTracingEnabled }}
load_module modules/ngx_otel_module.so;
{{- end }}

{{- /* A_28960 / A_25744: nginx error lines carry `client: <ip>`, `request:` and `referrer:` and the
     format cannot be changed. stdout is read by the operator (kubectl logs) and not redacted, so it
     only gets critical errors. The syslog line below keeps the default level; the gateway masks
     request, upstream and referrer there (transform/redact_nginx_request_target) and the client
     address on the way to the Diensthersteller (transform/dienst_hersteller). */}}
error_log /dev/stdout crit;
{{- if $.Values.telemetryGatewayEnabled }}
error_log syslog:server={{ include "telemetryGateway.hostname" $ }}:54526;
{{- end }}
pid /tmp/nginx.pid;

{{- if or $.Values.global.httpProxy $.Values.global.httpsProxy $.Values.global.allProxy }}
env HTTP_PROXY;
env http_proxy;
env HTTPS_PROXY;
env https_proxy;
env ALL_PROXY;
env all_proxy;
{{- end }}
{{- if $.Values.global.noProxy }}
env NO_PROXY;
env no_proxy;
{{- end }}

events {
    worker_connections {{ $.Values.pepproxy.workerConnections }};
    multi_accept on;
    use epoll;
}

http {
    include http_common.conf;

    {{- /* A_28960 / A_25744: the access log reaches the operator (kubectl logs, logs/dienst_hersteller),
         so it carries no client identifiers: no X-Forwarded-For, User-Agent or Referer, and no
         request target (paths and queries can hold identifiers such as push keys). $remote_addr is
         the address of the ingress. The format is our own and does not depend on the image's
         `main`; the OTel trace context ($otel_* only exist when ngx_otel_module is loaded) is
         appended with tracing. The syslog/http_proxy parser reads `trace_id=` and `span_id=`. */}}
    {{- $traceFields := "" }}
    {{- if $.Values.pepproxyTracingEnabled }}
    {{- $traceFields = " trace_id=$otel_trace_id span_id=$otel_span_id" }}
    {{- end }}
    log_format zeta_access '$remote_addr - $remote_user [$time_local] "$request_method - $server_protocol" '
                           '$status $body_bytes_sent ${request_time}s (${upstream_connect_time},${upstream_header_time},${upstream_response_time}){{ $traceFields }}';

    {{- /* $log_access (http_common.conf) is 0 for the loopback hop of decrypted ASL requests:
         that internal hop is not logged, only the outer request to /ASL */}}
    access_log /dev/stdout zeta_access if=$log_access;
    {{- if $.Values.telemetryGatewayEnabled }}
    access_log syslog:server={{ include "telemetryGateway.hostname" $ }}:54526 zeta_access if=$log_access;
    {{- end }}

    client_body_temp_path /tmp/client_body_temp;
    proxy_temp_path /tmp/proxy_temp;
    scgi_temp_path /tmp/scgi_temp;
    uwsgi_temp_path /tmp/uwsgi_temp;
    {{- with .clientMaxBodySize }}

    ## also applies to /ASL (asl.conf) and to the location a decrypted ASL request is passed to
    client_max_body_size {{ . }};
    {{- end }}

    ### Global Config

    pep_pdp_issuer {{ .pepIssuer }};
    {{- with .pepInternalUrl }}
    ## Internal address for OIDC discovery + JWKS only, so that traffic stays in
    ## the cluster instead of looping out through the ingress. `pep_pdp_issuer`
    ## above remains the expected `iss`; only the network path changes.
    pep_pdp_url {{ . }};
    {{- end }}

    ## Session revocation (SSE block list + reports). Follows pepInternalUrl so a
    ## non-standard authserver address or realm path needs no second setting.
    {{- $revocationBase := .pepInternalUrl | default "http://authserver/auth/realms/zeta-guard" }}
    pep_revocation_url {{ .pepRevocationUrl | default (printf "%s/zeta-guard-revocation" $revocationBase) }};
    ## server hosting PoPP entity statement at /.well-known/openid-federation
    ## optional if no locations use pep_require_popp
    {{- if .poppIssuer }}
    pep_popp_issuer {{ .poppIssuer }};
    pep_popp_validity "{{ .poppValidity }}";
    {{- end }}
    pep_http_client_connect_timeout {{ .httpClientConnectTimeoutInSeconds | default 2 }};
    pep_http_client_timeout {{ .httpClientTimeoutInSeconds | default 10 }};
    pep_http_client_accept_invalid_certs {{ .httpClientAcceptInvalidCerts | ternary "on" "off" }};
    ## enable or disable no-travel enforcement (ip address consistency)
    pep_no_travel {{ .noTravel | ternary "on" "off" }};
    {{- if $.Values.pepproxy.asl_enabled }}
    pep_asl_testing {{ .aslTestmode | ternary "on" "off" }};
    pep_asl_signer_cert /etc/nginx/signer_cert.pem;
    {{- if and $.Values.pepproxy.asl_hsm_key (not $.Values.pepproxy.hsmProxyAddr) }}
    {{- fail "pepproxy.asl_hsm_key requires pepproxy.hsmProxyAddr (ossl_hsm needs the HSM Proxy address)" }}
    {{- end }}
    pep_asl_signer_key "{{ $.Values.pepproxy.asl_hsm_key | default "/etc/nginx/signer_key.pem" }}";
    pep_asl_ca_cert /etc/nginx/issuer_cert.pem;
    pep_asl_roots_json /var/trust-data/roots.json;
    {{- with $.Values.pepproxy.aslRootCA }}
    pep_asl_root_ca {{ . | quote }};
    {{- end }}
    {{- with $.Values.pepproxy.aslOcsp }}
    ## cert: use AuthorityInformationAccess (AIA) from cert (default)
    ## off: disable OCSP checks
    ## https://ocsp.example.org: override responder, ignore cert AIA
    pep_asl_ocsp {{ . | quote }};
    {{- end }}
    {{- with $.Values.pepproxy.aslOcspTtl }}
    pep_asl_ocsp_ttl {{ . | quote }};
    {{- end }}
    {{- if $.Values.pepproxy.aslOcspSignerCert }}
    ## additional certificates trusted to sign the OCSP response
    pep_asl_ocsp_signer_cert /etc/nginx/ocsp_signer_cert.pem;
    {{- end }}
    {{- end }}

    ### Location Config

    ## These can be set per-location, but it is recommended to set them once globally, and
    ## only override in specific locations as needed.
    ## enable access phase handler to check access tokens, DPoP and, optionally, PoPP
    pep on;
    ## space separated list of required audiences
    pep_require_aud {{ .requiredAudience }};
    ## space separated list of required scopes
    {{- with .requiredScopes }}
    pep_require_scope {{ join " " . | quote }};
    {{- end }}
    ## clock leeway when checking exp,nbf,iat claims in s, default: 60
    # pep_leeway 60;
    ## implied dpop validity in s: iat + pep_dpop_validity + pep_leeway
    # pep_dpop_validity 300;
    ## validate PoPP header and pass decoded claims as ZETA-PoPP-Token-Content to upstream
    {{- if .poppIssuer }}
    pep_require_popp on;
    {{- end }}
    ## implied ppop validity in s
    # pep_ppop_validity 31536000;
    ## forward client data to upstream
    # pep_forward_client_data off;

    {{- with .proxyLocations }}

    ### Upstreams generated from pepproxy.nginxConf.proxyLocations
    {{- include "zeta-guard.pep-proxy-upstreams" (dict "root" $ "locations" .) | nindent 4 }}
    {{- end }}


    upstream authserver-upstream {
        server authserver:80 max_fails=1 fail_timeout=10s;
        ## reuse connections instead of opening one per request (TIME_WAIT budget)
        keepalive 32;
    }

    server {
        include server_common.conf;

        listen 8081 reuseport;
        {{- if and $.Values.pepproxy.hsmProxyAddr $.Values.pepproxy.hsmTlsCert $.Values.pepproxy.hsmTlsKeyId }}
        listen 8443 ssl reuseport;
        ssl_certificate {{ $.Values.pepproxy.hsmTlsCert | quote }};
        ## NOTE: set HSM_PROXY_ADDR="https://hsm:50051" environment variable to use
        ## store:hsm with the ossl_hsm provider
        ssl_certificate_key {{ printf "store:hsm:%s" $.Values.pepproxy.hsmTlsKeyId | quote }};
        {{- end }}

        {{- $.Values.pepproxy.tlsConfig | nindent 8 }}

        server_name pep-proxy-svc;

        # A_25669-01 / A_28439: bind the PEP-set headers once for the whole server
        # (strip client-supplied credentials and ZETA-* headers, Forwarded per RFC 7239).
        # Locations inherit this automatically. Exception: nginx proxy_set_header inheritance is
        # NOT additive — a location with its own proxy_set_header (e.g. a WebSocket upgrade or the
        # OpenShift cookie strip in /pep/) does not inherit the strips and must re-include
        # `proxy_headers.conf;` itself.
        include proxy_headers.conf;

        root /usr/share/nginx/html;

        {{- if $.Values.pepproxy.asl_enabled }}
        allow 127.0.0.1;
        deny all;

        include asl.conf;
        {{- end }}

        # Proxy OAuth Authorization Server metadata to Keycloak
        # Served as: http(s)://<host>/.well-known/oauth-authorization-server
        # Target:   http://authserver/auth/realms/zeta-guard/.well-known/zeta-guard-well-known
        location /.well-known/ {
            pep off;

            satisfy all;
            allow all;

            gzip on;
            default_type application/json;
            alias /srv/.well-known/;
            autoindex off;
            location = /.well-known/oauth-authorization-server {
                proxy_pass http://authserver/auth/realms/zeta-guard/.well-known/zeta-guard-well-known;
                proxy_http_version 1.1;
            }
            location = /.well-known/openid-federation {
                proxy_pass http://authserver/auth/realms/zeta-guard/.well-known/openid-federation;
                proxy_http_version 1.1;
            }
            {{- if $.Values.notificationService.enabled }}
            # A_29979/A_28436: NS's own protected-resource doc, on its resource subpath.
            {{- $nsSubpath := include "zeta-guard.ns-well-known-subpath" $ }}
            location = /.well-known/oauth-protected-resource/{{ $nsSubpath }} {
                alias /srv/.well-known/resources/{{ $nsSubpath }};
            }
            {{- end }}
        }

        # The RS API is internal only. Public ingress routes this prefix here
        # instead of through Tiger; return before authentication and ASL checks.
        location = /notification-service-rs {
            return 404;
        }
        location ^~ /notification-service-rs/ {
            return 404;
        }

        {{- if $.Values.authserver.adminHostname }}
        # Block public access to the Keycloak Admin REST API, the Admin Console and the
        # master realm — the latter carries the admin token endpoint (admin-cli direct
        # grant) and serves no ZETA traffic, which runs on the zeta-guard realm. Only
        # /auth/admin and /auth/realms/master are routed here (ingress-pep.yaml); every
        # other /auth/* path goes straight to the authserver via the zeta-guard-auth minion
        # and never reaches the PEP. The (/|$) suffix keeps the 403 on segment boundaries,
        # matching the Ingress pathType: Prefix that routes here, so a realm whose name
        # merely starts with "master" is not denied. Such a path still reaches the PEP —
        # the controller turns the Ingress path into a plain nginx prefix, which is not
        # segment-aware — and then answers 401 for want of a token, exactly as /auth/admin
        # has always behaved for e.g. /auth/administration. `return` runs in the rewrite
        # phase, so this answers before the PEP access check and before the server-level
        # "deny all" that asl_enabled adds.
        location ~ ^/auth/(admin|realms/master)(/|$) {
            return 403;
        }
        {{- end }}
        # The authserver paths of the client management are routed here by the Ingress / the
        # tiger-proxy (instead of the /auth minion) and closed, regardless of oidcFlowEnabled:
        # behind the PEP the authserver trusts zeta-client-data, so these paths must never be
        # reachable with a client-supplied header. 404 like a path that does not exist;
        # `return` runs before the PEP check. The authserver locations that forward client data
        # (below) include pep-auth.conf: the PEP's secret in zeta-pep-auth, without which the
        # authserver does not believe zeta-client-data (authserver/pep-shared-secret.yaml). Only
        # there — never on a location that proxies elsewhere.
        location ~ ^/auth/realms/zeta-guard/zeta/(clients|identity/email)(/|$) {
            return 404;
        }
        # The same holds for the zeta resource of every other realm and spelling — Keycloak serves
        # realm resources in every realm — and for the admin hostname, which routes the zeta
        # resource here (zeta-guard.ingress-admin-zeta-paths) as nothing else on it passes the PEP.
        # Only the gated bind-email locations below stay open: they are ^~ prefix locations, so
        # this regex is not consulted for them, and only for the exact realm name.
        location ~* ^/auth/realms/[^/]+/zeta(/|$) {
            return 404;
        }
        {{- $emailBindingAudience := printf "%s%s" $.Values.pepproxy.wellKnownBase $.Values.pepproxy.emailBindingResourceSuffix }}
        # E-mail binding of the registration (bind-email, /resend, /verify) on its public authserver
        # path, routed here by the Ingress / tiger-proxy on every stage (not tied to oidcFlowEnabled:
        # the authserver trusts zeta-client-data there). The reduced binding token carries
        # zeta:email-verify in both of its states and, via the claim mapper on that scope, the claims
        # the PEP checks. Its audience is pepproxy.emailBindingResourceSuffix, not the Guard audience:
        # the token is issued without an OPA decision and before the e-mail binding, so Fachdienst
        # locations (Guard audience) reject it. The authserver takes the caller from
        # zeta-client-data like the routes above.
        # Submitting an address (bind-email itself) also needs zeta:email-binding, which only the
        # token of an identity without a verified address carries. /resend and /verify are the
        # exceptions below, so any other spelling of the path falls under the stricter rule. All three
        # are ^~ so that the zeta-resource 404 above does not take them over.
        location ^~ /auth/realms/zeta-guard/zeta/identity/bind-email {
            proxy_pass http://authserver-upstream/auth/realms/zeta-guard/zeta/identity/bind-email;

            include proxy_headers.conf;
            proxy_set_header Host "authserver:80";
            include pep-auth.conf;
            proxy_http_version 1.1;
            proxy_set_header Connection "";

            pep on;
            pep_require_aud {{ $emailBindingAudience }};
            pep_require_popp off;
            pep_require_scope "zeta:email-binding zeta:email-verify";
            pep_forward_client_data on;
        }

        location ^~ /auth/realms/zeta-guard/zeta/identity/bind-email/resend {
            proxy_pass http://authserver-upstream/auth/realms/zeta-guard/zeta/identity/bind-email/resend;

            include proxy_headers.conf;
            proxy_set_header Host "authserver:80";
            include pep-auth.conf;
            proxy_http_version 1.1;
            proxy_set_header Connection "";

            pep on;
            pep_require_aud {{ $emailBindingAudience }};
            pep_require_popp off;
            pep_require_scope "zeta:email-verify";
            pep_forward_client_data on;
        }

        location ^~ /auth/realms/zeta-guard/zeta/identity/bind-email/verify {
            proxy_pass http://authserver-upstream/auth/realms/zeta-guard/zeta/identity/bind-email/verify;

            include proxy_headers.conf;
            proxy_set_header Host "authserver:80";
            include pep-auth.conf;
            proxy_http_version 1.1;
            proxy_set_header Connection "";

            pep on;
            pep_require_aud {{ $emailBindingAudience }};
            pep_require_popp off;
            pep_require_scope "zeta:email-verify";
            pep_forward_client_data on;
        }

        {{- if $.Values.authserver.config.oidcFlowEnabled }}

        # Client management of mobile users (authserver as resource server behind the PEP):
        # token, scope, DPoP, no-travel and block list are checked here, the caller reaches
        # the authserver as zeta-client-data. PoPP is off (nothing to prove at a provider).
        location = /zeta/clients {
            proxy_pass http://authserver-upstream/auth/realms/zeta-guard/zeta/clients;

            include proxy_headers.conf;
            proxy_set_header Host "authserver:80";
            include pep-auth.conf;
            proxy_http_version 1.1;
            proxy_set_header Connection "";

            pep on;
            pep_require_popp off;
            pep_require_scope "zeta:client-management";
            pep_forward_client_data on;
        }

        location /zeta/clients/ {
            proxy_pass http://authserver-upstream/auth/realms/zeta-guard/zeta/clients/;

            include proxy_headers.conf;
            proxy_set_header Host "authserver:80";
            include pep-auth.conf;
            proxy_http_version 1.1;
            proxy_set_header Connection "";

            pep on;
            pep_require_popp off;
            pep_require_scope "zeta:client-management";
            pep_forward_client_data on;
        }

        # E-mail change of the identity (+ /verify, /resend); bind-email/* of the registration stays on /auth.
        location = /zeta/identity/email {
            proxy_pass http://authserver-upstream/auth/realms/zeta-guard/zeta/identity/email;

            include proxy_headers.conf;
            proxy_set_header Host "authserver:80";
            include pep-auth.conf;
            proxy_http_version 1.1;
            proxy_set_header Connection "";

            pep on;
            pep_require_popp off;
            pep_require_scope "zeta:client-management";
            pep_forward_client_data on;
        }

        location /zeta/identity/email/ {
            proxy_pass http://authserver-upstream/auth/realms/zeta-guard/zeta/identity/email/;

            include proxy_headers.conf;
            proxy_set_header Host "authserver:80";
            include pep-auth.conf;
            proxy_http_version 1.1;
            proxy_set_header Connection "";

            pep on;
            pep_require_popp off;
            pep_require_scope "zeta:client-management";
            pep_forward_client_data on;
        }
        {{- end }}
        {{- with .proxyLocations }}

        ### Locations generated from pepproxy.nginxConf.proxyLocations
        {{- include "zeta-guard.pep-proxy-locations" (dict "root" $ "locations" .) | nindent 8 }}
        {{- end }}
        {{- if $.Values.notificationService.enabled }}
        {{- $nsAudience := printf "%s%s" $.Values.pepproxy.wellKnownBase $.Values.notificationService.wellKnownResourceSuffix }}
        # A_29979: bundled notification-service (push facade). /push/v1 is the FdV
        # API basePath; only scope-table operations are exposed, the rest denied below.
        # A_29979/A_29976: the NS is a distinct resource server, so each location
        # overrides pep_require_aud with the NS resource identifier ($nsAudience, =
        # the well-known `resource`); a Fachdienst-scoped token MUST NOT be accepted.
        # DPoP/exp/nbf/iat/iss stay covered by the global pep config; scope is per
        # location. A_29978 user-object binding stays with the NS (ZETA-User-Info).
        # NS well-known advertises zeta_asl_use: not_supported, so each location uses
        # "satisfy all; allow all;" to override asl_enabled's server-wide "deny all".
        # Token/DPoP/scope enforcement stays in effect.
        # PoPP off per location (pep_require_popp off): an insured managing her own
        # push registrations has no provider visit to prove.
        location = /push/v1/pushers {
            satisfy all;
            allow all;
            limit_except GET { deny all; }
            pep_require_aud {{ $nsAudience }};
            pep_require_popp off;
            pep_require_scope "notification.pusher.read";
            proxy_pass http://notification-service-fdv:8080/pushers;
            proxy_http_version 1.1;
        }
        location = /push/v1/pushers/set {
            satisfy all;
            allow all;
            limit_except POST { deny all; }
            pep_require_aud {{ $nsAudience }};
            pep_require_popp off;
            pep_require_scope "notification.pusher.write";
            proxy_pass http://notification-service-fdv:8080/pushers/set;
            proxy_http_version 1.1;
        }
        location = /push/v1/channels {
            satisfy all;
            allow all;
            limit_except GET { deny all; }
            pep_require_aud {{ $nsAudience }};
            pep_require_popp off;
            pep_require_scope "notification.channel.read";
            proxy_pass http://notification-service-fdv:8080/channels;
            proxy_http_version 1.1;
        }
        # GET/POST /channels/{pushkey} need different scopes on one path; pep_require_scope
        # is one set per location, so dispatch by method via the error_page-redirect trick.
        location ~ ^/push/v1/channels/([^/]+)$ {
            satisfy all;
            allow all;
            pep_require_popp off;
            set $ns_pushkey $1;
            error_page 418 = @notification_channel_pushkey_get;
            error_page 421 = @notification_channel_pushkey_post;
            if ($request_method = GET) { return 418; }
            if ($request_method = POST) { return 421; }
            return 405;
        }
        # Map /push/v1 to the upstream path via variable proxy_pass ($is_args$args
        # re-appends the query a variable URI would drop). Leaves $uri untouched, so
        # the DPoP htu check still sees the original /push/v1/... the client signed —
        # a `rewrite ... break` would mutate $uri first and break the htu comparison.
        location @notification_channel_pushkey_get {
            satisfy all;
            allow all;
            pep_require_aud {{ $nsAudience }};
            pep_require_popp off;
            pep_require_scope "notification.channel.read";
            proxy_pass http://notification-service-fdv:8080/channels/$ns_pushkey$is_args$args;
            proxy_http_version 1.1;
        }
        location @notification_channel_pushkey_post {
            satisfy all;
            allow all;
            pep_require_aud {{ $nsAudience }};
            pep_require_popp off;
            pep_require_scope "notification.channel.write";
            proxy_pass http://notification-service-fdv:8080/channels/$ns_pushkey$is_args$args;
            proxy_http_version 1.1;
        }
        # A_29974: route is always present; when history is off the scope isn't issued so
        # this 403s, and the NS 404s (defence in depth).
        location /push/v1/history/ {
            satisfy all;
            allow all;
            limit_except GET { deny all; }
            pep_require_aud {{ $nsAudience }};
            pep_require_popp off;
            pep_require_scope "notification.history.read";
            proxy_pass http://notification-service-fdv:8080/history/;
            proxy_http_version 1.1;
        }
        # Deny everything else under /push/v1/ so only the routes above are reachable
        # (explicit 403 regardless of asl_enabled).
        location /push/v1/ {
            satisfy all;
            allow all;
            pep_require_popp off;
            return 403;
        }
        {{- end }}
        {{- if and (ne (trim (default "" .locations)) "") (contains "fachdienstUrl" .locations) (eq (default "" .fachdienstUrl) "") }}
        {{- fail "pepproxy.nginxConf: `locations` references `fachdienstUrl` but it is empty — either set fachdienstUrl or migrate to proxyLocations" }}
        {{- end }}
        {{- tpl .locations $ | nindent 8 }}
    }

    {{- if $.Values.pepproxyTracingEnabled }}
    otel_exporter {
        endpoint {{ include "telemetryGateway.hostname" $ }}:4317;
    }
    otel_trace on;
    otel_trace_context propagate;
    otel_resource_attr "service.version" "{{ $.Chart.Version }}";
    otel_service_name "{{ include "pep-proxy.otel-service-name" $ }}";
    otel_span_attr http.request.method_original $request_method;
    otel_span_attr client.address               $zeta_client_address;
    otel_span_attr app.installation.id          $zeta_client_id;
    otel_span_attr is_asl                       $zeta_is_asl;
    otel_span_attr product.id                   $zeta_product_id;
    otel_span_attr product.version              $zeta_product_version;
    otel_span_attr profession.oid               $zeta_profession_oid;

    {{- end }}

    server {
        listen 8080 reuseport;

        location = /status {
            {{- if $.Values.pepproxyTracingEnabled }}
            otel_trace off;
            {{- end }}
            pep off;
            access_log off;
            stub_status;
        }
    }
}

{{- end }}
{{- end -}}
