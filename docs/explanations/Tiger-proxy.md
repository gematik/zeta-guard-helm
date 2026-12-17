# Introduction

The Tiger proxy is a component of the Tiger test framework developed by gematik (https://github.com/gematik/app-Tiger).

In this project a standalone Tiger proxy is deployed as a reverse proxy to intercept, decrypt and analyse requests that are routed through the proxy
to enable the evaluation of exhaustive component and integration tests with deep insights on the wire.

# Setup

The Tiger proxy is deployed in standalone mode. Requests are routed through a proxy port (`tiger-proxy.proxyConfig.proxyPort`) while certain management tasks are available through a dedicated admin port (`tiger-proxy.proxyConfig.adminPort`).

To route requests through the proxy, the routing targets of the central `Ingress` ressource are modified depending on the `zeta-guard.routeViaTigerProxy` flag.

The Tiger proxy itself defines routes (`tiger-proxy.proxyConfig.proxyRoutes[]`) that are responsible for forwarding incoming requests to the correct backend service.

OTLP HTTP exporters can use Tiger as a forward proxy. Each exporter keeps its collector address in
`endpoint` and selects Tiger with `proxy_url: http://tiger-proxy`. Clearing `proxy_url` removes Tiger
from that exporter's path. The dedicated reverse-proxy endpoint `http://tiger-proxy:4138` is also
available for configurations that define a `/telemetry/gateway` route to a collector.

When PoPP metadata is served through Tiger Proxy, the proxy route list must also expose the externally visible
federation and key endpoints that the PEP stack relies on: `/.well-known/openid-federation`,
`/.well-known/signed-jwks`, and the `/popp` base path. In the default setup these routes are
forwarded to the `popp-statics` Service from the `popp-mocks` chart.
