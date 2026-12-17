{{ define "opa.policyRego" -}}
{{ required "zeta-guard.opaPolicy.policyRego must be set (Rego v1 policy)" .Values.opaPolicy.policyRego }}
{{- end }}

{{ define "opa.opentelemetryGatewayService" -}}
opentelemetrygateway:
  url: http://{{ include "telemetryGateway.hostname" . }}:49152
  allow_insecure_tls: true
{{ end }}

{{/*
  Never render an empty 'service:' for decision_logs or status: OPA fills an empty
  service in with the FIRST configured service (v1/plugins/{logs,status}/plugin.go —
  "for backwards compatibility"), which in bundle mode is the policy registry. OPA
  then POSTs its status updates to <registry>/status/ once per bundle poll and the
  registry answers 403 Forbidden. The fallback only applies when no local sink is
  configured, so a block with console/prometheus off and no service must be dropped
  entirely rather than emitted with an empty service.
*/}}
{{ define "opa.common_config" -}}
{{- $gateway := .Values.telemetryGatewayEnabled -}}
{{- if or $gateway .Values.opa.logDecisions -}}
decision_logs:
  console: {{ .Values.opa.logDecisions | ternary "true" "false" }}
  {{- if $gateway }}
  service: opentelemetrygateway
  reporting:
    min_delay_seconds: {{ .Values.opa.decisionLogs.reporting.min_delay_seconds }}
    max_delay_seconds: {{ .Values.opa.decisionLogs.reporting.max_delay_seconds }}
  {{- end }}
{{- end }}
{{- if .Values.opaDistributedTracingEnabled }}
distributed_tracing:
  type: grpc
  address: {{ include "telemetryGateway.hostname" . }}:4317
  service_name: "ZETA Guard PDP policy engine"
{{- end }}
{{- if or $gateway .Values.opa.logStatusUpdates .Values.opaStatusPrometheus }}
status:
  console: {{ .Values.opa.logStatusUpdates | ternary "true" "false" }}
  prometheus: {{ .Values.opaStatusPrometheus | ternary "true" "false" }}
  {{- if $gateway }}
  service: opentelemetrygateway
  {{- end }}
{{- end }}
{{ end }}

{{/* configuration for OPA without bundles */}}
{{ define "opa.configYaml" -}}
{{ include "opa.common_config" . }}
{{- if .Values.telemetryGatewayEnabled }}
services:
  {{ include "opa.opentelemetryGatewayService" .  | nindent 2 }}
{{- end }}
{{- end }}

{{/*
  Helper: opa.simBundleResource
  The simulation bundle resource, opa.simulation.bundle.resource. Required — it is not
  derived from opa.bundle.resource: the gematik PIP names simulation bundles differently
  per environment (test: .../zeta-policies-tu/vsdm-policy-sim:latest, PU:
  .../zeta-policies-sim/vsdm-policy:latest) and not for every product. The former "-sim"
  tag suffix pointed at a non-existent bundle, and opa-simulation failed at runtime with
  404 instead of at render.
  Only call this when opa.bundle.enabled=true.
*/}}
{{ define "opa.simBundleResource" -}}
{{- required "opa.simulation.bundle.resource is required when opa.bundle.enabled=true and opa.simulation.enabled=true: set it to the simulation policy bundle of your environment, or set opa.simulation.enabled=false" .Values.opa.simulation.bundle.resource -}}
{{- end }}

{{/*
  Helper: opa.simVerification
  Effective bundle verification settings for the simulation instance, as JSON.
  Uses opa.simulation.bundle.verification if non-empty; otherwise the shared opa.bundle.verification.
*/}}
{{ define "opa.simVerification" -}}
{{- (.Values.opa.simulation.bundle).verification | default .Values.opa.bundle.verification | toJson -}}
{{- end }}

{{/* configuration for OPA with bundles */}}
{{ define "opa.bundleConfigYaml" }}
{{- /* Support both direct call (.) and parameterized call (dict "ctx" . "bundleResource" "..." "verification" <dict>). */ -}}
{{- $ctx := .ctx | default . }}
{{- $bundleResource := .bundleResource | default $ctx.Values.opa.bundle.resource }}
{{- $token := "" }}
{{- $wif := $ctx.Values.opa.workloadIdentityFederation }}
{{- $useWif := (and $wif $wif.enabled) | default false }}
{{- $secretRef := $ctx.Values.opa.bundle.credentials.secretRef }}
{{- $useSecret := (and (not $useWif) $secretRef $secretRef.name) }}
{{- $pp := $ctx.Values.provisioningProcessor }}
{{- $useRegistryCa := or $pp.provisioningContainerCaSecretRef $pp.provisioningContainerCaConfigMapRef }}

{{- include "opa.common_config" $ctx -}}

services:
  {{- if $ctx.Values.telemetryGatewayEnabled }}
  {{- include "opa.opentelemetryGatewayService" $ctx | nindent 2 -}}
  {{- end }}
  {{ required "opa.bundle.serviceName is required when bundle.enabled=true" $ctx.Values.opa.bundle.serviceName }}:
    {{- if $ctx.Values.opa.bundle.url }}
    url: {{ $ctx.Values.opa.bundle.url | quote }}
    {{- end }}
    type: oci
    {{- if $useSecret }}
    credentials:
      bearer:
        scheme: "Basic"
        token: "${CREDENTIAL_TOKEN}"
    {{- else if $useWif }}
    credentials:
      bearer:
        # GAR erwartet Basic mit Benutzer "oauth2accesstoken" und Passwort=<ACCESS_TOKEN>.
        # OPA setzt den Authorization-Header basierend auf scheme/token_path.
        # Datei-Inhalt muss daher "oauth2accesstoken:<ACCESS_TOKEN>" sein.
        scheme: "Basic"
        token_path: "/var/run/secrets/gcp/token"
    {{- end }}
    {{- if $useRegistryCa }}
    tls:
      # CA of the bundle registry, mounted from
      # provisioningProcessor.provisioningContainerCaSecretRef / ...CaConfigMapRef.
      ca_cert: "/var/registry-ca/ca.crt"
      # append the image's system CA pool, so a publicly trusted registry keeps working
      system_ca_required: true
    {{- end }}
bundles:
  authz:
    service: {{ $ctx.Values.opa.bundle.serviceName | quote }}
    resource: {{ required "opa.bundle.resource is required when bundle.enabled=true" $bundleResource | quote }}
    persist: true
    polling:
      min_delay_seconds: {{ $ctx.Values.opa.bundle.polling.min_delay_seconds }}
      max_delay_seconds: {{ $ctx.Values.opa.bundle.polling.max_delay_seconds }}
    {{- $verif := .verification | default $ctx.Values.opa.bundle.verification }}
    {{- if $verif.enabled }}
    {{- if or (not $verif.keyId) (eq (len (trim $verif.keyId)) 0) }}
    {{- fail "a non empty value opa.bundle.verification.keyId is mandantory" }}
    {{- end }}
    signing:
      keyid: {{ $verif.keyId | quote }}
      {{- if $verif.scope }}
      scope: {{ $verif.scope | quote }}
      {{- end }}
    {{- end }}
{{- if $verif.enabled }}
keys:
  {{ $verif.keyId }}:
    algorithm: {{ default "ES256" $verif.algorithm }}
    {{/* 'key' will be set via --set-file */}}
{{- end }}

persistence_directory: /var/opa
{{- end -}}

{{/*
  OPA configuration *fragment* for the simulation instance — NOT a complete config.

  The simulation config is built in opa-policy-configmap.yaml from the very same
  "opa.bundleConfigYaml" helper as the active instance (only bundle resource and
  verification are parameterised); this fragment is then merged over it with
  mergeOverwrite. It therefore only carries what actually differs: the telemetry
  receiver service and the decision-log / status / tracing names pointing at it.
  Without a telemetry-gateway it collapses to the tracing service name (or to
  nothing at all) — see the note on "opa.common_config" for why it must not fall
  back to an empty 'service:'.
*/}}
{{ define "opa-simulation.config" -}}
{{ $serviceName := "opa_receiver_for_simulation" -}}
{{- if .Values.telemetryGatewayEnabled }}
decision_logs:
  service: {{ $serviceName }}
services:
  {{ $serviceName }}:
    url: http://{{ include "telemetryGateway.hostname" . }}:49153
    allow_insecure_tls: true
status:
  service: {{ $serviceName }}
{{- end }}
{{- if .Values.opaDistributedTracingEnabled }}
distributed_tracing:
  service_name: "ZETA Guard PDP policy engine (simulation)"
{{- end }}
{{- end }}

{{/* Renews the opa-gcp-token Secret. */}}
{{- define "opa.tokenRenewerScript" -}}
set -euo pipefail
echo "Beginne Token-Erneuerung..."

# 1. K8s Service Account Token aus dem projizierten Volume lesen
K8S_TOKEN=$(cat /var/run/secrets/sts.googleapis.com/serviceaccount/token)

# 2. Token beim GCP Security Token Service (STS) gegen ein GCP Access Token tauschen
# JSON-Payload für STS aufbauen
{{- $resourceNameOfIdentityProvider := include "gematik.full-resource-name-of-identity-provider" . }}
GCP_STS_SCOPE="https://www.googleapis.com/auth/cloud-platform"
read -r -d '' STS_PAYLOAD << JSON || true
{
  "grant_type": "urn:ietf:params:oauth:grant-type:token-exchange",
  "subject_token_type": "urn:ietf:params:oauth:token-type:jwt",
  "requested_token_type": "urn:ietf:params:oauth:token-type:access_token",
  "subject_token": "${K8S_TOKEN}",
  "audience": "{{ $resourceNameOfIdentityProvider }}",
  "scope": "${GCP_STS_SCOPE}"
}
JSON

# Debug: STS Payload (ohne sensiblen Token-Inhalt)
echo "STS Payload (redacted):" >&2
echo "$STS_PAYLOAD" | sed -E 's/("subject_token"\s*:\s*")([^"]+)(")/\1<REDACTED>\3/' >&2
echo "" >&2

# K8s JWT gegen kurzlebiges GCP Access Token eintauschen (mit Debug-Ausgabe)
HTTP_CODE=$(curl -s -o /tmp/sts.json -w "%{http_code}" -X POST \
  "https://sts.googleapis.com/v1/token" \
  --json "$STS_PAYLOAD")
command -v python3 >/dev/null 2>&1 || { echo "python3 not found in image" >&2; exit 1; }
GCP_ACCESS_TOKEN=$(python3 -c 'import json; print(json.load(open("/tmp/sts.json")).get("access_token",""))')

if [ "$HTTP_CODE" != "200" ] || [ -z "$GCP_ACCESS_TOKEN" ] || [ "$GCP_ACCESS_TOKEN" = "null" ]; then
  echo "FEHLER: STS Aufruf fehlgeschlagen (HTTP $HTTP_CODE)." >&2
  echo "STS Antwort:" >&2
  cat /tmp/sts.json >&2 || true
  echo "" >&2
  echo "Verwendete Audience: {{ $resourceNameOfIdentityProvider }}" >&2
  echo "Verwendeter Scope: $GCP_STS_SCOPE" >&2
  # uncomment when debugging
  #echo "Verwendeter token: $K8S_TOKEN" >&2
  exit 1
fi

# 3. GSA-Impersonation: STS Access Token gegen GSA Access Token tauschen (GAR-kompatibel)
IAM_CRED_URL="https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/{{ .Values.opa.workloadIdentityFederation.sts.sa }}:generateAccessToken"
echo "used url for impersonation: $IAM_CRED_URL"

IMP_HTTP_CODE=$(curl -s -o /tmp/imp.json -w "%{http_code}" -X POST \
  "$IAM_CRED_URL" \
  --oauth2-bearer "${GCP_ACCESS_TOKEN}" \
  --json '{"scope":["https://www.googleapis.com/auth/cloud-platform"],"lifetime":"3600s"}')
IMP_TOKEN=$(python3 -c 'import json; print(json.load(open("/tmp/imp.json")).get("accessToken",""))')

if [ "$IMP_HTTP_CODE" != "200" ] || [ -z "$IMP_TOKEN" ] || [ "$IMP_TOKEN" = "null" ]; then
  echo "FEHLER: GSA-Impersonation fehlgeschlagen (HTTP $IMP_HTTP_CODE)." >&2
  echo "Antwort IAM Credentials API:" >&2
  cat /tmp/imp.json >&2 || true
  exit 1
fi

# 4. Das Secret 'opa-gcp-token' mit dem neuen, base64-kodierten Token patchen
# Für GAR via Basic muss der Dateiinhalt exakt "oauth2accesstoken:<ACCESS_TOKEN>" sein.
# Zuerst die Klartext-Datei, dann base64-kodiere den Dateiinhalt.
echo -n "oauth2accesstoken:${IMP_TOKEN}" > /tmp/gar_basic.txt
ENCODED_TOKEN=$(base64 -w0 /tmp/gar_basic.txt 2>/dev/null || base64 /tmp/gar_basic.txt | tr -d '\n')

kubectl patch secret opa-gcp-token --type=merge -p "{\"data\":{\"token\":\"${ENCODED_TOKEN}\"}}"
kubectl annotate --overwrite secret opa-gcp-token last-updated="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"

echo "Kubernetes Secret 'opa-gcp-token' aktualisiert (Basic-Präfix gesetzt)."
{{- end }}
