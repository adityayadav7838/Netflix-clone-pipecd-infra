# Netflix Clone Kubernetes Platform — Step-by-Step Production Upgrade Guide

This document provides the complete, verbose, step-by-step implementation guide and verified outputs for upgrading the local `kind-pipecd-lab` cluster from a basic local setup to a production-grade Kubernetes platform without disrupting running workloads (`netflix-clone`, `ingress-nginx`, and `PipeCD`).

---

## 1. Architecture & Tool Decisions

### Implemented & Verified Stack
| Step | Tool(s) | Namespace | Purpose |
|---|---|---|---|
| **Step 1** | **Headlamp** (`0.46.0`) | `headlamp` | Visual Kubernetes Web UI with `cluster-admin` RBAC token login |
| **Step 2** | **Inspektor Gadget** (`v0.58.1`) | `gadget` | Kernel-level eBPF debugging (`trace_tcp`, `trace_dns`, `trace_open`) without pod shells |
| **Step 3** | **OpenBao** (`v2.7.3`) + **ESO** (`v2.15.0`) | `openbao`, `external-secrets` | Encrypted KV v2 secret store + GitOps `ExternalSecret` sync via Kubernetes Auth |
| **Step 4** | **OpenObserve** (`v1.1.2`) + **OpenTelemetry Collector** (`0.166.0`) | `observability` | Single-pod logs/metrics/traces backend + DaemonSet OTel Collector (`file_log`, `kubelet_stats`, `otlp`) |
| **Step 5** | **Wolfi** + **`apko`** (`v1.5.8`) + **`werf`** (`v2.85.0`) | CI / Build | Zero-CVE Wolfi NGINX runtime, SPDX SBOM generation, JSON logs, and immutable Git SHA / content tags |

### Deferred / Skipped Tools
- **Step 6 — Cilium + Hubble (Planned Maintenance):** Replacing `kindnet` with Cilium requires recreating the `kind` cluster (`networking.disableDefaultCNI: true`), which resets PipeCD MySQL/MinIO and OpenBao PVC state. Kept for last so all manifests are saved first.
- **Step 7 — Dapr (Optional):** Only needed when adding backend microservices alongside the React SPA.
- **Jaeger & Zipkin (Skipped):** Superseded by OpenObserve + OpenTelemetry Collector (single-pod observability footprint fits a 15 GiB RAM host).

### Important Design Rule: PipeCD Safety
PipeCD's `piped` agent watches `infra/k8s/overlays/local/`. All platform tools (Headlamp, Gadget, OpenBao, ESO, OpenObserve, OTel Collector) are stored under `infra/k8s/platform/<tool>/` in dedicated namespaces so PipeCD never overwrites or conflicts with platform infrastructure.

---

## 2. Step 1 — Headlamp (Cluster Web UI)

### Input: Declarative Helm Values (`infra/k8s/platform/headlamp/values.yaml`)
```yaml
replicaCount: 1

serviceAccount:
  create: true
  name: headlamp-admin

clusterRoleBinding:
  create: true
  clusterRoleName: cluster-admin

service:
  type: ClusterIP
  port: 80

ingress:
  enabled: true
  ingressClassName: nginx
  hosts:
    - host: headlamp.localhost
      paths:
        - path: /
          type: Prefix
    - host: headlamp.local
      paths:
        - path: /
          type: Prefix

resources:
  requests:
    cpu: 50m
    memory: 64Mi
  limits:
    cpu: 200m
    memory: 256Mi
```

### Commands Executed
```bash
helm repo add headlamp https://kubernetes-sigs.github.io/headlamp/
helm repo update headlamp
helm upgrade --install headlamp headlamp/headlamp \
  --namespace headlamp --create-namespace \
  -f infra/k8s/platform/headlamp/values.yaml \
  --wait --timeout 180s
```

### Verified Outputs
- **Helm release:** `headlamp/headlamp` (`0.46.0`), `STATUS: deployed`.
- **Pod:** `headlamp/headlamp-dc5b7ffcf-lj6nv` (`1/1 Running`, `0` restarts).
- **Ingress:** `headlamp.localhost,headlamp.local` $\rightarrow$ `localhost:80`.
- **HTTP check:** `curl -sI http://headlamp.localhost:8080/` $\rightarrow$ `HTTP/1.1 200 OK`.
- **Generate UI Login Token:**
  ```bash
  kubectl create token headlamp-admin --namespace headlamp --duration=24h
  ```

---

## 3. Step 2 — Inspektor Gadget (eBPF Kernel Debugging)

### Input: Declarative Helm Values (`infra/k8s/platform/gadget/values.yaml`)
```yaml
image:
  pullPolicy: IfNotPresent

config:
  containerdSocketPath: "/run/containerd/containerd.sock"
  daemonLogLevel: "info"

resources:
  requests:
    cpu: 50m
    memory: 128Mi
  limits:
    cpu: 500m
    memory: 512Mi
```

### Commands Executed
```bash
# 1. Install Inspektor Gadget DaemonSet via OCI Helm chart
helm upgrade --install gadget \
  oci://ghcr.io/inspektor-gadget/inspektor-gadget/charts/gadget \
  --version 0.58.1 \
  --namespace gadget --create-namespace \
  -f infra/k8s/platform/gadget/values.yaml \
  --wait --timeout 360s

# 2. Install matching kubectl-gadget CLI plugin (v0.58.1)
curl -fsSL -o /tmp/kubectl-gadget.tar.gz \
  https://github.com/inspektor-gadget/inspektor-gadget/releases/download/v0.58.1/kubectl-gadget-linux-amd64-v0.58.1.tar.gz
tar -xzf /tmp/kubectl-gadget.tar.gz -C /tmp kubectl-gadget
install -m 0755 /tmp/kubectl-gadget ~/.local/bin/kubectl-gadget
rm -f /tmp/kubectl-gadget.tar.gz /tmp/kubectl-gadget
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
```

### Troubleshooting Note (Docker Bridge DNS)
When switching host networks, Docker's bridge DNS (`172.19.0.1:53`) inside `pipecd-lab-control-plane` returned `server misbehaving` during `ghcr.io` pulls. Restarting Docker from a regular host terminal (outside IDE `NoNewPrivs` sandboxes) resolved it:
```bash
sudo systemctl restart docker
sudo docker start pipecd-lab-control-plane
kubectl delete pod -n gadget -l app.kubernetes.io/name=gadget
```

### Verified Outputs
- **Version match:** `kubectl gadget version` $\rightarrow$ `Client version: v0.58.1`, `Server version: v0.58.1`.
- **Pod:** `gadget/gadget-r85wx` (`1/1 Running`).
- **Live eBPF TCP Trace Output (`kubectl gadget run trace_tcp:v0.58.1 -n netflix-clone --timeout 5` while hitting `http://netflix-clone.local:8080/`):**
  ```text
  K8S.NODE                 K8S.NAMESPACE  K8S.PODNAME                     COMM   PID    SRC                                      DST               TYPE
  pipecd-lab-control-plane netflix-clone  netflix-clone-589f8d7ccf-7cfhq  nginx  62949  p/netflix-clone/netf…589f8d7ccf-7cfhq:80 r/10.244.0.1:57228 accept
  pipecd-lab-control-plane netflix-clone  netflix-clone-589f8d7ccf-7cfhq  nginx  62949  p/netflix-clone/netf…589f8d7ccf-7cfhq:80 r/10.244.0.1:57228 close
  ```

---

## 4. Step 3 — OpenBao + External Secrets Operator (ESO)

### Input 1: OpenBao Helm Values (`infra/k8s/platform/openbao/values.yaml`)
```yaml
injector:
  enabled: false

server:
  enabled: true
  standalone:
    enabled: true
  dataStorage:
    enabled: true
    size: 1Gi
  resources:
    requests:
      cpu: 50m
      memory: 128Mi
    limits:
      cpu: 250m
      memory: 256Mi
  ingress:
    enabled: true
    ingressClassName: nginx
    pathType: Prefix
    hosts:
      - host: openbao.localhost
        paths: []
      - host: openbao.local
        paths: []

ui:
  enabled: true
  serviceType: ClusterIP
```

### Input 2: ESO Helm Values (`infra/k8s/platform/eso/values.yaml`)
```yaml
installCRDs: true
replicaCount: 1

resources:
  requests:
    cpu: 25m
    memory: 64Mi
  limits:
    cpu: 200m
    memory: 192Mi
```

### Commands Executed
```bash
# 1. Add Helm repos and deploy OpenBao + ESO
helm repo add openbao https://openbao.github.io/openbao-helm
helm repo add external-secrets https://charts.external-secrets.io
helm repo update openbao external-secrets

helm upgrade --install openbao openbao/openbao \
  --version 0.30.8 --namespace openbao --create-namespace \
  -f infra/k8s/platform/openbao/values.yaml

helm upgrade --install external-secrets external-secrets/external-secrets \
  --version 2.15.0 --namespace external-secrets --create-namespace \
  -f infra/k8s/platform/eso/values.yaml --wait --timeout 360s

# 2. Initialize & unseal OpenBao (unseal key & root token saved locally at ~/.openbao-pipecd-lab-init.json)
kubectl exec -n openbao openbao-0 -- bao operator init -key-shares=1 -key-threshold=1 -format=json \
  > ~/.openbao-pipecd-lab-init.json
chmod 600 ~/.openbao-pipecd-lab-init.json
UNSEAL_KEY=$(awk '/"unseal_keys_b64":/{getline; gsub(/[", ]/, ""); print}' ~/.openbao-pipecd-lab-init.json)
kubectl exec -n openbao openbao-0 -- bao operator unseal "$UNSEAL_KEY"

# 3. Enable KV v2, store live secrets, and enable Kubernetes Auth for ESO
ROOT_TOKEN=$(awk -F'"' '/"root_token":/{print $4}' ~/.openbao-pipecd-lab-init.json)
kubectl exec -i -n openbao openbao-0 -- env BAO_TOKEN="$ROOT_TOKEN" sh -s <<'EOF'
bao secrets enable -path=secret kv-v2
bao kv put secret/netflix-clone/tmdb TMDB_V3_API_KEY="<tmdb-key>"
bao kv put secret/netflix-clone/dockerhub .dockerconfigjson="<dockerconfigjson>"
bao auth enable kubernetes
bao write auth/kubernetes/config kubernetes_host="https://kubernetes.default.svc"
bao policy write eso-netflix-clone - <<'POLICY'
path "secret/data/netflix-clone/*" { capabilities = ["read"] }
path "secret/metadata/netflix-clone/*" { capabilities = ["read", "list"] }
POLICY
bao write auth/kubernetes/role/eso-netflix-clone \
  bound_service_account_names=external-secrets \
  bound_service_account_namespaces=external-secrets \
  policies=eso-netflix-clone ttl=1h
EOF
```

### Input 3: `ClusterSecretStore` (`infra/k8s/platform/eso/cluster-secret-store.yaml`)
```yaml
apiVersion: external-secrets.io/v1
kind: ClusterSecretStore
metadata:
  name: openbao-backend
spec:
  provider:
    vault:
      server: "http://openbao.openbao.svc.cluster.local:8200"
      path: "secret"
      version: "v2"
      auth:
        kubernetes:
          mountPath: "kubernetes"
          role: "eso-netflix-clone"
          serviceAccountRef:
            name: "external-secrets"
            namespace: "external-secrets"
```

### Input 4: `ExternalSecret` (`infra/k8s/platform/eso/external-secrets-netflix-clone.yaml`)
```yaml
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: tmdb-api-key
  namespace: netflix-clone
spec:
  refreshInterval: 1h
  secretStoreRef:
    name: openbao-backend
    kind: ClusterSecretStore
  target:
    name: tmdb-api-key
    creationPolicy: Owner
    deletionPolicy: Retain
  data:
    - secretKey: TMDB_V3_API_KEY
      remoteRef:
        key: netflix-clone/tmdb
        property: TMDB_V3_API_KEY
---
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: dockerhub-credentials
  namespace: netflix-clone
spec:
  refreshInterval: 1h
  secretStoreRef:
    name: openbao-backend
    kind: ClusterSecretStore
  target:
    name: dockerhub-credentials
    creationPolicy: Owner
    deletionPolicy: Retain
    template:
      type: kubernetes.io/dockerconfigjson
  data:
    - secretKey: .dockerconfigjson
      remoteRef:
        key: netflix-clone/dockerhub
        property: .dockerconfigjson
```

### Verified Outputs
- **OpenBao status:** `Initialized: true`, `Sealed: false`, `Version: 2.7.3`, `Storage Type: pebbledb` (`1Gi` PVC).
- **ClusterSecretStore (`kubectl get clustersecretstore openbao-backend`):**
  ```text
  NAME              AGE   STATUS   CAPABILITIES   READY
  openbao-backend   3s    Valid    ReadWrite      True
  ```
- **ExternalSecrets (`kubectl get externalsecret -n netflix-clone`):**
  ```text
  NAME                    STORETYPE            STORE             REFRESH INTERVAL   STATUS         READY   LAST SYNC
  dockerhub-credentials   ClusterSecretStore   openbao-backend   1h                 SecretSynced   True    4s
  tmdb-api-key            ClusterSecretStore   openbao-backend   1h                 SecretSynced   True    4s
  ```
- **SHA-256 Integrity Check (Before vs. After ESO):**
  - `tmdb-api-key`: `3746c6a0b116806b63a6b09f4ff901c071276cd31379830aa359b75bb24ea73a` (identical)
  - `dockerhub-credentials`: `62890eae3d9405e1a0995e9b7142fcffb5b2ea88eff975466d3a1cc37b74412a` (identical)
- **OpenBao UI:** `http://openbao.localhost:8080/` (`HTTP/1.1 200 OK`).
- **If the cluster/pod restarts**, unseal OpenBao with:
  ```bash
  UNSEAL_KEY=$(awk '/"unseal_keys_b64":/{getline; gsub(/[", ]/, ""); print}' ~/.openbao-pipecd-lab-init.json)
  kubectl exec -n openbao openbao-0 -- bao operator unseal "$UNSEAL_KEY"
  ```

---

## 5. Step 4 — OpenTelemetry + OpenObserve (Logs, Metrics & Traces)

### Input 1: OpenObserve Credentials in OpenBao & ESO (`infra/k8s/platform/observability/openobserve-external-secret.yaml`)
- Stored `ZO_ROOT_USER_EMAIL`, `ZO_ROOT_USER_PASSWORD`, and `OTLP_AUTH_HEADER` in OpenBao at `secret/observability/openobserve`.
- Added OpenBao policy `eso-observability` to role `eso-netflix-clone`.
- Synced `ExternalSecret/openobserve-auth` into namespace `observability`.

### Input 2: OpenObserve Standalone Values (`infra/k8s/platform/observability/openobserve-values.yaml`)
```yaml
persistence:
  enabled: true
  size: 2Gi

auth:
  existingRootUserSecret:
    name: "openobserve-auth"
    emailKey: "ZO_ROOT_USER_EMAIL"
    passwordKey: "ZO_ROOT_USER_PASSWORD"

config:
  ZO_LOCAL_MODE: "true"
  ZO_LOCAL_MODE_STORAGE: "disk"
  ZO_UI_ENABLED: "true"

resources:
  requests:
    cpu: 50m
    memory: 192Mi
  limits:
    cpu: 500m
    memory: 512Mi

ingress:
  enabled: true
  className: "nginx"
  annotations:
    nginx.ingress.kubernetes.io/enable-cors: "true"
  hosts:
    - host: openobserve.localhost
      paths:
        - path: /
          pathType: Prefix
    - host: openobserve.local
      paths:
        - path: /
          pathType: Prefix
  tls: []
```

### Input 3: OpenTelemetry Collector Values (`infra/k8s/platform/observability/otel-collector-values.yaml`)
```yaml
mode: daemonset

image:
  repository: ghcr.io/open-telemetry/opentelemetry-collector-releases/opentelemetry-collector-k8s
  pullPolicy: IfNotPresent

presets:
  logsCollection:
    enabled: true
    includeCollectorLogs: false
  kubernetesAttributes:
    enabled: true
  kubeletMetrics:
    enabled: true

extraEnvs:
  - name: OTLP_AUTH_HEADER
    valueFrom:
      secretKeyRef:
        name: openobserve-auth
        key: OTLP_AUTH_HEADER

resources:
  requests:
    cpu: 50m
    memory: 128Mi
  limits:
    cpu: 300m
    memory: 384Mi

ingress:
  enabled: true
  ingressClassName: nginx
  annotations:
    nginx.ingress.kubernetes.io/enable-cors: "true"
    nginx.ingress.kubernetes.io/cors-allow-origin: "*"
  hosts:
    - host: otel.localhost
      paths:
        - path: /
          pathType: Prefix
          port: 4318

config:
  receivers:
    kubelet_stats:
      insecure_skip_verify: true
    otlp:
      protocols:
        http:
          endpoint: ${env:MY_POD_IP}:4318
          cors:
            allowed_origins:
              - "http://netflix-clone.local:8080"
              - "http://localhost:8080"
              - "*"

  exporters:
    otlp_http/openobserve:
      endpoint: "http://openobserve-openobserve-standalone.observability.svc.cluster.local:5080/api/default"
      headers:
        Authorization: "${env:OTLP_AUTH_HEADER}"
        stream-name: "default"

  service:
    pipelines:
      logs:
        exporters: [otlp_http/openobserve]
      metrics:
        exporters: [otlp_http/openobserve]
      traces:
        exporters: [otlp_http/openobserve]
```

### Commands Executed
```bash
helm repo add openobserve https://charts.openobserve.ai
helm repo add open-telemetry https://open-telemetry.github.io/opentelemetry-helm-charts
helm repo update openobserve open-telemetry

helm upgrade --install openobserve openobserve/openobserve-standalone \
  --version 1.1.10 --namespace observability \
  -f infra/k8s/platform/observability/openobserve-values.yaml --wait --timeout 360s

helm upgrade --install otel-collector open-telemetry/opentelemetry-collector \
  --version 0.184.1 --namespace observability \
  -f infra/k8s/platform/observability/otel-collector-values.yaml --wait --timeout 360s
```

### Verified Outputs
- **Pods (`kubectl get pods -n observability`):**
  - `openobserve-openobserve-standalone-0`: `1/1 Running`
  - `openobserve-openobserve-standalone-blocked-metrics-...`: `1/1 Running`
  - `otel-collector-opentelemetry-collector-agent-nhf6r`: `1/1 Running`
- **Live Ingestion (from `openobserve-openobserve-standalone-0` logs):**
  ```text
  POST /api/default/v1/logs HTTP/1.1 200
  POST /api/default/v1/metrics HTTP/1.1 200
  ```
- **OTLP Trace Smoke Test (`POST http://otel.localhost:8080/v1/traces`):** `HTTP/1.1 200 OK` (`{"partialSuccess":{}}`).
- **OpenObserve Streams Registered:** `logs` (`default`), `traces` (`default`), and `metrics` (`container_cpu_*`, `container_memory_*`, `container_filesystem_*`).
- **OpenObserve UI:** `http://openobserve.localhost:8080/` (Email: `admin@netflix-clone.local`).

---

## 6. Step 5 — Wolfi + `apko` + `werf` (Hardened Supply Chain & Immutable Tagging)

### Input 1: Declarative Wolfi Runtime (`infra/apko/wolfi-nginx.apko.yaml`)
```yaml
contents:
  keyring:
    - https://packages.wolfi.dev/os/wolfi-signing.rsa.pub
  repositories:
    - https://packages.wolfi.dev/os
  packages:
    - wolfi-baselayout
    - ca-certificates-bundle
    - nginx-stable
    - nginx-stable-config
    - busybox

archs:
  - x86_64

entrypoint:
  command: /usr/bin/nginx -g "daemon off;"

work-dir: /usr/share/nginx/html
```
*(Note: Wolfi's `nginx-stable` installs its binary at `/usr/bin/nginx` rather than `/usr/sbin/nginx`.)*

### Input 2: Structured JSON NGINX Config (`Application-Code/nginx.conf`)
Configures SPA fallback (`try_files $uri $uri/ /index.html;`) and JSON access logs (`json_combined` to `/dev/stdout`) so OpenObserve parses HTTP status, method, URI, and `request_time` directly.

### Input 3: Hardened Wolfi Dockerfile (`Application-Code/Dockerfile`)
```dockerfile
FROM node:20-alpine AS builder
WORKDIR /app
COPY package*.json yarn.lock ./
RUN yarn install --frozen-lockfile
COPY . .
ENV VITE_APP_TMDB_V3_API_KEY="__TMDB_V3_API_KEY__"
ENV VITE_APP_API_ENDPOINT_URL="https://api.themoviedb.org/3"
RUN yarn build && yarn cache clean

FROM cgr.dev/chainguard/wolfi-base:latest
RUN apk add --no-cache nginx-stable nginx-stable-config busybox
WORKDIR /usr/share/nginx/html
COPY --from=builder /app/dist .
COPY nginx.conf /etc/nginx/nginx.conf
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh
EXPOSE 80
ENTRYPOINT ["/entrypoint.sh"]
```

### Input 4: `werf` Config (`werf.yaml`) & Updated GitHub Actions CI (`.github/workflows/ci.yaml`)
- **`werf.yaml`:**
  ```yaml
  project: netflix-clone
  configVersion: 1
  ---
  image: netflix-clone
  dockerfile: Application-Code/Dockerfile
  context: Application-Code
  ```
- **`.github/workflows/ci.yaml`:**
  1. Runs `apko build infra/apko/wolfi-nginx.apko.yaml wolfi-nginx:ci /tmp/wolfi-nginx.tar --sbom-path sbom-out` and uploads `wolfi-nginx-sbom-<sha>` SPDX artifact.
  2. Builds & pushes `Application-Code/Dockerfile` (Wolfi runtime) tagged with immutable `${{ steps.vars.outputs.sha }}` (and `latest`).
  3. Updates `infra/k8s/overlays/local/kustomization.yaml` to the new Git SHA tag and commits back to `main`, triggering PipeCD canary rollout.

### Commands Executed & Verified Outputs
```bash
# Installed apko v1.5.8 and werf v2.85.0 into ~/.local/bin/
mkdir -p /tmp/wolfi-sbom
apko build infra/apko/wolfi-nginx.apko.yaml aditya9811/wolfi-nginx:local /tmp/wolfi-nginx.tar --sbom-path /tmp/wolfi-sbom
```
- **Daemonless `apko build` Output:**
  - Installed `wolfi-baselayout (20230201-r31)`, `glibc-2.44 (2.44-r32)`, `openssl-4.0 / 3.6`, `busybox (1.38.0-r4)`, `nginx-stable (1.30.2-r0)`, `nginx-stable-config (1.30.2-r0)`.
  - Produced **12 MB** OCI tarball `/tmp/wolfi-nginx.tar` (layer digest `sha256:7b821a358a7e399da267787d1f5252443dc72e367f2f6c227997baaf46c3a892`).
  - Produced SPDX SBOMs: `sbom-index.spdx.json` (`4.3K`) and `sbom-x86_64.spdx.json` (`104K`).
- **Kustomize Validation:** `kubectl kustomize infra/k8s/overlays/local` exited `0`.

### Next Action to Roll Out the Wolfi Image via PipeCD
When you commit and push `Application-Code/` + `infra/apko/` + `.github/workflows/ci.yaml` to `main`:
1. GitHub Actions builds the Wolfi image, attaches the SPDX SBOM artifact, pushes `<dockerhub-user>/netflix-clone:<7-char-sha>`, and updates `infra/k8s/overlays/local/kustomization.yaml`.
2. PipeCD detects the `kustomization.yaml` commit and executes `K8S_CANARY_ROLLOUT` $\rightarrow$ `WAIT_APPROVAL` $\rightarrow$ `K8S_PRIMARY_ROLLOUT` $\rightarrow$ `K8S_CANARY_CLEAN`.

*(Or locally from an external terminal with `docker` access, run `./infra/scripts/build-and-load.sh --dockerhub-username aditya9811 --dockerhub-password <token>` or `werf build --repo aditya9811/netflix-clone`.)*

---

## 7. Step 6 — Planned Maintenance: Cilium + Hubble (eBPF CNI & L7 Policies)

Because swapping `kindnet` for **Cilium** requires recreating the `kind` cluster (`disableDefaultCNI: true`), run this only during a planned reset after committing your `infra/k8s/platform/` files:

1. Update `infra/kind/cluster-config.yaml` with:
   ```yaml
   networking:
     disableDefaultCNI: true
     kubeProxyMode: "none"
   ```
2. Recreate cluster (`kind delete cluster --name pipecd-lab && kind create cluster --name pipecd-lab --config infra/kind/cluster-config.yaml`).
3. Install Cilium + Hubble via Helm:
   ```bash
   helm repo add cilium https://helm.cilium.io/
   helm upgrade --install cilium cilium/cilium --namespace kube-system \
     --set kubeProxyReplacement=true \
     --set k8sServiceHost=pipecd-lab-control-plane \
     --set k8sServicePort=6443 \
     --set hubble.enabled=true \
     --set hubble.relay.enabled=true \
     --set hubble.ui.enabled=true
   ```
4. Re-apply `ingress-nginx`, `headlamp`, `gadget`, `openbao` + `eso`, `observability`, and `pipecd`, then apply an L7 `CiliumNetworkPolicy` restricting `netflix-clone` ingress to `GET`/`HEAD` on port `80` from `ingress-nginx`.

---

## 8. Quick Reference — Live Cluster URLs & Verification Commands

| Service | URL | Login / Retrieval Command |
|---|---|---|
| **Netflix Clone App** | `http://netflix-clone.local:8080/` | Public SPA |
| **PipeCD GitOps UI** | `http://localhost:9090/` | PipeCD project credentials |
| **Headlamp K8s UI** | `http://headlamp.localhost:8080/` | `kubectl create token headlamp-admin -n headlamp --duration=24h` |
| **OpenBao UI** | `http://openbao.localhost:8080/` | `root_token` in `~/.openbao-pipecd-lab-init.json` |
| **OpenObserve UI** | `http://openobserve.localhost:8080/` | Email: `admin@netflix-clone.local`; Password: `kubectl get secret openobserve-auth -n observability -o jsonpath='{.data.ZO_ROOT_USER_PASSWORD}' \| base64 -d` |

