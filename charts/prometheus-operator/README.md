# prometheus-operator chart

Umbrella chart for the ODG observability stack:

- **prometheus-operator** (templated here, CRDs under `crds/`)
- **kube-state-metrics** (vendored subchart, `charts/kube-state-metrics-*.tgz`)
- **perses** (vendored subchart, `charts/perses-*.tgz`, aliased `perses-app`) — dashboards UI
  - `perses-app.enabled: false` by default in values.yaml

Perses is installed without its operator: it has no CRDs; dashboards and datasources are
plain ConfigMaps labeled `perses.dev/resource: "true"` in the release namespace, which the
perses sidecar copies into its provisioning folder. See [`dashboards/README.md`](dashboards/README.md)
for the dashboard workflow (UI as scratchpad, git as source of truth).

## Bumping vendored subcharts

```sh
cd charts/prometheus-operator
rm charts/<subchart>-*.tgz
helm pull <repo>/<subchart> --version <version> -d charts/
# update the version in Chart.yaml, then:
helm dependency update .
```

(see the comment block in `Chart.yaml` for the exact repo coordinates per subchart)

### perses is patched after pulling

> `helm dependency update` re-downloads the pristine upstream tgz and wipes the patch —
> always re-run the script after it, or patch the tgz after any dependency update.

The vendored `perses-*.tgz` is not byte-identical to upstream. Upstream assembles its
image in `templates/statefulset.yaml` as `{{ .Values.image.registry }}/{{ .Values.image.name }}:...`
— incompatible with OCM's flat `host/path/image` relocation format. After pulling a new
version (Renovate postUpgradeTask), re-apply the patch:

```sh
./scripts/patch-perses-chart.sh charts/prometheus-operator/charts/perses-<version>.tgz
```

The script swaps the two inline image lines for `{{ include "perses-app.image" . }}` /
`"perses-app.sidecar.image"` (resolved by the chart's `templates/helpers/_odg.tpl`, which
consumes an optional flat `image.repository` + `image.tag` and falls back to the upstream
registry/name/version assembly otherwise), and extends `values.schema.json` with the new
keys. It exits non-zero if upstream's template changed shape, so bumps can't silently
skip it.

## Running next to an external OTel stack (e.g. Kyma Telemetry)

If an OpenTelemetry stack already exists on the cluster, don't deploy the `telemetry` chart's collector. Only the
metrics-operator (ODG backlog / pod gauges) is needed from it:

```yaml
# telemetry chart
collector:
  enabled: false                 # no DaemonSet / cluster collector / config / netpols / ServiceMonitors
otelMetrics:
  enabled: false                 # requires the bundled collector
prometheus:
  integration:
    enabled: false
metrics:
  dataSink:
    endpoint: grpc://telemetry-otlp-metrics.kyma-system.svc.cluster.local:4317   # gateway of the external stack

# prometheus-operator chart
prometheus:
  otlp:
    enabled: true                # Prometheus accepts OTLP at /api/v1/otlp/v1/metrics
    allowFromNamespaces: [kyma-system]
pvcUsageAlert:
  enabled: false                 # KubePersistentVolumeClaimUsageHigh needs volume labels only the bundled collector provides
odgServiceLabel: service         # pushed metrics keep `service`; scraped ones have `exported_service`
```

The external stack then has to forward its metrics to Prometheus, e.g. with a Kyma `MetricPipeline` whose OTLP/HTTP output
points to `http://prometheus-operated.<namespace>.svc:9090` with `path: /api/v1/otlp/v1/metrics`.

The `k8s-otel-overview` dashboard is source-agnostic: it uses the OTel metric names (`k8s_pod_*`, `k8s_deployment_*`), which the Kyma
runtime input provides as well. Only `k8s_node_condition` ("Nodes Ready" panel) exists solely with the bundled collector.

## Alertmanager: Slack notifications

`alertmanager.enabled=true` and `alertmanager.slack.enabled=true` route all alerts to a Slack channel via `chat.postMessage` with a bot token
(scope `chat:write`). The credentials come from one of:

- values `alertmanager.slack.apiURL` / `alertmanager.slack.token`: the chart renders the Secret `alertmanager-slack` (the token passes through
  Helm values and the release history), or
- an existing Secret in the release namespace, e.g. from an external secret operator or created out of band:

  ```yaml
  alertmanager:
    enabled: true
    slack:
      enabled: true
      channel: "#odg-alerts"
      existingSecret:
        name: my-slack-credentials   # keys below must exist in it
        apiURLKey: apiURL            # default
        tokenKey: token              # default
  ```

  ```sh
  kubectl -n <ns> create secret generic my-slack-credentials \
    --from-literal=apiURL=https://slack.com/api/chat.postMessage --from-literal=token=xoxb-...
  ```

## Network policies and access to the UIs

The release namespace gets a namespace-wide default-deny NetworkPolicy (`networkPolicy.defaultDeny`, default `true`) plus scoped allow rules
for each component. Prometheus, Alertmanager and Perses have no authentication, so the policies are the access control:

- Alertmanager (`:9093`) only accepts traffic from Prometheus. Its API takes silences without authentication.
- Perses (`:8080`) only accepts Prometheus (its `/metrics` scrape) and runs read-only (`perses-app.config.security.readonly`). Add namespaces that need to reach
  it to `networkPolicy.persesAllowFromNamespaces`.
- Prometheus (`:9090`) accepts Perses, itself and the namespaces in `prometheus.otlp.allowFromNamespaces`.

`kubectl port-forward` goes through the kubelet and is not affected by NetworkPolicies, so it keeps working for operators.

Prometheus scrapes kubelet cAdvisor with its own projected ServiceAccount token (`templates/scrapeconfigs.yaml`). The kubelet certificate
is not verified (`insecure_skip_verify`): Gardener kubelet serving certificates are issued by a separate CA (`ca-kubelet`), which is not part of
the ServiceAccount `ca.crt` (the cluster CA). Verifying them would require mounting the kubelet CA into Prometheus.
