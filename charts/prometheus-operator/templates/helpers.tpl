{{- define "image" -}}
{{- if $.ref -}}
{{ $.ref }}
{{- else -}}
{{- if hasPrefix "sha256:" (required "$.tag is required" $.tag) -}}
{{ required "$.repository is required" $.repository }}@{{ required "$.tag is required" $.tag }}
{{- else -}}
{{ required "$.repository is required" $.repository }}:{{ required "$.tag is required" $.tag }}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Override kube-state-metrics subchart image helper so OCM relocation uses the same flat
repository:tag format as the other images in this chart, instead of KSM's registry/repository:tag
split which is incompatible with OCM's .repository attribute (full host/path/image string).
When image.repository is set (by OCM), use it directly as the full host/path/image reference.
When unset, fall through to KSM's native registry+repository assembly so defaults still work.
*/}}
{{- define "kube-state-metrics.image" -}}
{{- $tag := default (printf "v%s" .Chart.AppVersion) .Values.image.tag -}}
{{- if .Values.image.repository -}}
  {{- if hasPrefix "sha256:" $tag -}}
{{ .Values.image.repository }}@{{ $tag }}
  {{- else -}}
{{ .Values.image.repository }}:{{ $tag }}
  {{- end -}}
{{- else if .Values.image.sha -}}
  {{- if .Values.global.imageRegistry -}}
{{- printf "%s/%s:%s@%s" .Values.global.imageRegistry "kube-state-metrics/kube-state-metrics" $tag .Values.image.sha -}}
  {{- else -}}
{{- printf "%s/%s:%s@%s" .Values.image.registry "kube-state-metrics/kube-state-metrics" $tag .Values.image.sha -}}
  {{- end -}}
{{- else -}}
  {{- if .Values.global.imageRegistry -}}
{{- printf "%s/%s:%s" .Values.global.imageRegistry "kube-state-metrics/kube-state-metrics" $tag -}}
  {{- else -}}
{{- printf "%s/%s:%s" .Values.image.registry "kube-state-metrics/kube-state-metrics" $tag -}}
  {{- end -}}
{{- end -}}
{{- end -}}

{{/*
Plain semver (v<major>.<minor>.<patch>) of an image tag for the operator CRs' `spec.version`, which the
operator parses as semver to gate features. Drops a pinned digest (`@sha256:...`) and suffixes such as
`-distroless`, which semver would treat as a pre-release. Renders nothing if the tag carries no version
(e.g. a bare `sha256:...`), so callers can omit the field.
*/}}
{{- define "image.version" -}}
{{- regexFind "^v?[0-9]+\\.[0-9]+\\.[0-9]+" (required "$.tag is required" $.tag) -}}
{{- end -}}

{{/*
Egress rules shared by the NetworkPolicies of this chart. Usage:
  egress:
    {{- include "netpol.egress.dns" . | nindent 4 }}
    {{- include "netpol.egress.apiserver" . | nindent 4 }}
No CIDR is pinned: pod, service and apiserver addresses differ per landscape, so the rules are port-scoped.
*/}}
{{- define "netpol.egress.dns" -}}
# DNS: kube-dns ClusterIP and, on Gardener, the node-local DNS cache (169.254.20.10, ports 8053/5353)
- to:
    - ipBlock:
        cidr: 0.0.0.0/0
  ports:
    - { port: 53, protocol: UDP }
    - { port: 53, protocol: TCP }
- to:
    - ipBlock:
        cidr: 169.254.20.10/32
  ports:
    - { port: 53, protocol: UDP }
    - { port: 53, protocol: TCP }
    - { port: 8053, protocol: UDP }
    - { port: 8053, protocol: TCP }
    - { port: 5353, protocol: UDP }
    - { port: 5353, protocol: TCP }
{{- end -}}

{{- define "netpol.egress.apiserver" -}}
# kube-apiserver: Gardener injects its (possibly public) address into every pod, 443 on most clusters, 6443 on Gardener shoots
- to:
    - ipBlock:
        cidr: 0.0.0.0/0
  ports:
    - { port: 443, protocol: TCP }
    - { port: 6443, protocol: TCP }
{{- end -}}
