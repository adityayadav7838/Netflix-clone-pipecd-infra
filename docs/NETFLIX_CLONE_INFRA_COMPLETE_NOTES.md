# Netflix Clone Production Kubernetes & GitOps Platform — Complete Architecture & Engineering Notes

> **Audience:** Any engineer cloning this repository from scratch who wants to understand **what** every component does, **why** it exists, **when** it executes, and **how** the entire end-to-end flow works from a developer `git push` to live HTTP traffic, observability, and GitOps delivery.

---

## 1. Project Overview & Goals

This repository pairs a **Netflix Clone React SPA** (`Application-Code/`, built with TypeScript, Vite, Redux Toolkit, and Material UI, consuming The Movie Database [TMDB] v3 REST API) with a **production-grade on-premises Kubernetes platform** running locally on `kind` (Kubernetes-in-Docker).

Instead of stopping at a basic `docker run` or `kubectl apply`, this project implements the core pillars of an enterprise Kubernetes platform with **zero cloud provider dependencies**:

| Platform Pillar | Tool(s) Used | Why It Exists in Production |
|---|---|---|
| **Local Kubernetes Runtime** | `kind` (`cluster-config.yaml`) | Simulates a real multi-component Kubernetes cluster locally with host port mappings (`8080`, `9090`), removing manual `kubectl port-forward`. |
| **Infrastructure as Code (IaC)** | OpenTofu (`infra/tofu/`) | Declaratively provisions namespaces, environment separation (`dev`, `staging`, `prod`), and base secrets using local kubeconfig. |
| **Manifest Templating** | Kustomize (`infra/k8s/`) | Separates environment-agnostic `base/` manifests from environment-specific `overlays/{local,staging,prod}/`. |
| **Ingress & Traffic Routing** | `nginx-ingress-controller` | Exposes workloads cleanly via `Ingress` rules (`netflix-clone.local`, `headlamp.localhost`, `openbao.localhost`, `openobserve.localhost`) over `ClusterIP` Services. |
| **GitOps Continuous Delivery** | PipeCD (`piped` + `.pipe.yaml`) | Watches `infra/k8s/overlays/local` in GitHub and automates progressive `K8S_CANARY_ROLLOUT` -> `WAIT_APPROVAL` -> `K8S_PRIMARY_ROLLOUT` -> `K8S_CANARY_CLEAN`. |
| **Hardened Container Supply Chain** | Chainguard Wolfi + `apko` + `werf` + GitHub Actions | Replaces Alpine runtime with minimal Wolfi (`nginx-stable`), generates SPDX SBOMs, eliminates mutable `:latest` tags in favor of immutable 7-char Git SHAs. |
| **Secret Management** | OpenBao + External Secrets Operator (ESO) | Keeps real API keys and registry credentials out of Git and OpenTofu state; syncs secrets into Kubernetes via `ExternalSecret` CRDs and Kubernetes Auth. |
| **Observability (Logs, Metrics, Traces)** | OpenTelemetry Collector + OpenObserve | Collects container stdout/stderr JSON logs, kubelet CPU/memory stats, and OTLP traces into one lightweight Rust backend. |
| **Kernel eBPF Debugging** | Inspektor Gadget (`kubectl gadget`) | Traces live TCP sockets, DNS lookups, and file opens from the Linux kernel without needing shells inside hardened containers. |
| **Cluster Web UI** | Headlamp | Provides visual inspection of Pods, Events, Logs, Ingresses, and Custom Resources (`ExternalSecret`, `ClusterSecretStore`). |

---

## 2. Repository Folder Structure (Production Layout)

```text
.
├── .github/workflows/
│   ├── ci.yaml                             # App CI: apko SBOM + Wolfi build/push + Kustomize SHA bump
│   └── infra-validate.yml                  # Infra CI: OpenTofu fmt/validate + Kustomize render checks
├── .kiro/
│   ├── steering/gangsta-infra.md           # Governance rules (Spec is Law, Rule of Truth, Response Contract)
│   └── specs/
│       ├── netflix-clone-pipecd-infra/     # Initial PipeCD + K8s + Terraform spec
│       └── netflix-clone-prod-upgrade/     # Production upgrade spec
├── Application-Code/
│   ├── .dockerignore                       # Excludes node_modules, dist, .git from Docker context
│   ├── Dockerfile                          # Multi-stage: node:20-alpine builder -> cgr.dev/chainguard/wolfi-base
│   ├── entrypoint.sh                       # Runtime injection of TMDB_V3_API_KEY into built JS bundle
│   ├── nginx.conf                          # Non-root-compatible Wolfi config (user nobody, /tmp paths, JSON logs, SPA fallback)
│   └── src/                                # React + TypeScript + Vite SPA source
├── Architecture-Flowchart/                 # Interactive HTML architecture explorer
├── docs/
│   ├── NETFLIX_CLONE_INFRA_COMPLETE_NOTES.md / .docx   # Deep-dive scratch-to-end notes
│   └── PROD_UPGRADE_STEP_BY_STEP_GUIDE.md / .docx      # Command-by-command implementation log
├── infra/
│   ├── apko/
│   │   └── wolfi-nginx.apko.yaml           # Declarative Wolfi OCI base + SPDX SBOM specification
│   ├── kind/
│   │   └── cluster-config.yaml             # kind cluster with extraPortMappings (80->8080, 30236->9090)
│   ├── tofu/
│   │   ├── modules/namespace/              # Reusable OpenTofu module for Kubernetes namespaces
│   │   └── envs/{dev,staging,prod}/        # Environment roots + terraform.tfvars.example
│   ├── k8s/
│   │   ├── base/                           # Environment-agnostic Deployment, ClusterIP Service, Ingress, Namespace
│   │   ├── overlays/
│   │   │   ├── local/                      # PipeCD-watched overlay (.pipe.yaml + kustomization.yaml)
│   │   │   ├── staging/                    # Staging overlay (image tag: staging)
│   │   │   └── prod/                       # Prod overlay (image tag: prod)
│   │   └── platform/                       # Platform Helm values & CRs (kept separate from PipeCD app overlay)
│   │       ├── headlamp/values.yaml
│   │       ├── gadget/values.yaml
│   │       ├── openbao/values.yaml
│   │       ├── eso/{values.yaml,cluster-secret-store.yaml,external-secrets-netflix-clone.yaml}
│   │       └── observability/{openobserve-external-secret.yaml,openobserve-values.yaml,otel-collector-values.yaml}
│   └── scripts/
│       ├── bootstrap.sh                    # 1-command reproducible setup for fresh clones
│       └── build-and-load.sh               # Manual DockerHub build & push helper
├── werf.yaml                               # GitOps-reproducible build definition
├── .gitignore
└── README.md
```

### Why `infra/k8s/platform/` Is Separate From `infra/k8s/overlays/local/`
PipeCD's `piped` agent watches `infra/k8s/overlays/local/` and reconciles everything rendered by that Kustomize path into the `netflix-clone` namespace. Keeping Helm values and cluster-wide platform CRDs (`headlamp`, `gadget`, `openbao`, `eso`, `observability`) under `infra/k8s/platform/` prevents PipeCD from pruning or conflicting with platform add-ons while keeping all configuration declarative in Git.

---

## 3. End-to-End Lifecycle & Data Flows (How, Why, and When Everything Works)

### Flow 1 — Code Change to Live Pod (CI + GitOps Pipeline)

```text
Developer pushes to main (Application-Code/** or infra/apko/**)
  │
  ▼
GitHub Actions (.github/workflows/ci.yaml)
  ├─ 1. Downloads apko v1.5.8 -> builds wolfi-nginx.apko.yaml -> uploads SPDX SBOM artifact
  ├─ 2. Docker Buildx builds Application-Code/Dockerfile:
  │      - Stage 1 (node:20-alpine): yarn install + tsc && vite build
  │        (bakes literal placeholder "__TMDB_V3_API_KEY__" into dist/assets/*.js)
  │      - Stage 2 (cgr.dev/chainguard/wolfi-base): installs nginx-stable, nginx-stable-config, busybox
  │        copies dist/, nginx.conf, and entrypoint.sh
  ├─ 3. Pushes aditya9811/netflix-clone:<7-char-sha> and :latest to DockerHub
  └─ 4. Updates infra/k8s/overlays/local/kustomization.yaml newTag -> <7-char-sha> and commits to main
  │
  ▼
PipeCD Agent (piped pod in pipecd namespace, polling every ~1m)
  ├─ Detects commit touched infra/k8s/overlays/local/
  ├─ Renders manifests with `kustomize build`
  └─ Executes .pipe.yaml 4-stage pipeline:
       1. K8S_CANARY_ROLLOUT (1 canary replica)
       2. WAIT_APPROVAL (10m timeout; human approves in PipeCD UI at http://localhost:9090/)
       3. K8S_PRIMARY_ROLLOUT (rolls out new Wolfi pod; keeps old pod alive until readinessProbe passes)
       4. K8S_CANARY_CLEAN (deletes temporary canary resources)
```

**Why immutable 7-character Git SHA tags matter:**
Using `:latest` breaks GitOps reproducibility because Kubernetes cannot tell whether `:latest` changed without polling the registry, and rolling back to `:latest` is impossible. Pinning `newTag: <7-char-sha>` guarantees every Git commit maps 1-to-1 to an exact container image.

---

### Flow 2 — Runtime Secret Injection (Zero Secrets in Git or Images)

**Why not pass `TMDB_V3_API_KEY` at `docker build` time?**
Vite compiles `import.meta.env.VITE_APP_TMDB_V3_API_KEY` directly into static JavaScript files. If you pass a real key during `docker build`, anyone who pulls the public image from DockerHub can extract your API key in seconds.

**How runtime injection solves it:**
1. **Build time (`Dockerfile`):** `ENV VITE_APP_TMDB_V3_API_KEY="__TMDB_V3_API_KEY__"` compiles the harmless placeholder string into the JS bundle.
2. **Secret storage (`OpenBao` + `ESO`):**
   - The real `TMDB_V3_API_KEY` (and `dockerhub-credentials`) is stored encrypted inside **OpenBao** (`pebbledb` PVC) at `secret/netflix-clone/tmdb` and `secret/netflix-clone/dockerhub`.
   - **External Secrets Operator (ESO)** authenticates to OpenBao using Kubernetes `TokenReview` (`auth/kubernetes/role/eso-netflix-clone` bound to the `external-secrets` ServiceAccount) via `ClusterSecretStore/openbao-backend`.
   - `ExternalSecret/tmdb-api-key` syncs the secret into Kubernetes `Secret/tmdb-api-key` in namespace `netflix-clone` every `1h`.
3. **Pod startup (`entrypoint.sh`):**
   - Kubernetes mounts `TMDB_V3_API_KEY` from `Secret/tmdb-api-key` into the container's environment (`deployment.yaml`).
   - Before NGINX starts, `/entrypoint.sh` runs `sed -i "s|__TMDB_V3_API_KEY__|${KEY}|g"` across `/usr/share/nginx/html/assets/*.js`, then runs `exec nginx -g "daemon off;"` (PID 1).
   - If the secret is missing or empty, `entrypoint.sh` falls back safely to `""` (degraded API mode without crashing the container).

---

### Flow 3 — Live HTTP Traffic Path (Browser to Container)

```text
User Browser (http://netflix-clone.local:8080/)
  │  1. /etc/hosts resolves netflix-clone.local -> 127.0.0.1
  │  2. Host port 8080 -> kind extraPortMappings -> node container port 80
  ▼
nginx-ingress-controller (ingress-nginx namespace)
  │  3. Matches Ingress host: netflix-clone.local (ingressClassName: nginx)
  ▼
ClusterIP Service: netflix-clone (port 80 -> targetPort 80)
  │  4. Load-balances to Ready pods matching selector app=netflix-clone
  ▼
Pod: netflix-clone (Wolfi nginx-stable 1.30.2-r0)
  ├─ Readiness Probe: HTTP GET / :80 every 10s (initialDelay 5s)
  ├─ Liveness Probe:  HTTP GET / :80 every 15s (initialDelay 10s, failureThreshold 3)
  ├─ Resources:       requests 50m CPU / 64Mi RAM | limits 200m CPU / 128Mi RAM
  └─ Serves /usr/share/nginx/html with SPA fallback (`try_files $uri $uri/ /index.html;`)
```

**Important architectural insight about the React SPA:**
Because React executes inside the user's browser, requests to `https://api.themoviedb.org/3` originate from the **user's browser**, not from inside the NGINX pod. Inside the cluster, the pod strictly serves static JS/CSS/image assets.

---

### Flow 4 — Observability & Kernel Telemetry Flow

1. **Structured JSON Access Logs:** `Application-Code/nginx.conf` writes JSON logs (`time`, `remote_addr`, `method`, `uri`, `status`, `body_bytes_sent`, `request_time`, `http_user_agent`) directly to `/dev/stdout`.
2. **OpenTelemetry Collector DaemonSet (`observability` namespace):**
   - `file_log` receiver tails `/var/log/pods/*/*/*.log` across all namespaces.
   - `kubelet_stats` receiver scrapes node/pod/container CPU, memory, and filesystem metrics from kubelet (`${env:K8S_NODE_IP}:10250` with `insecure_skip_verify: true`).
   - `otlp` receiver listens on gRPC (`4317`) and HTTP (`4318`, exposed via Ingress `http://otel.localhost:8080` with CORS enabled for browser tracing).
   - `k8s_attributes` processor enriches every log, metric, and trace with `k8s.namespace.name`, `k8s.pod.name`, `k8s.deployment.name`.
   - `memory_limiter` + `batch` processors protect memory (`384Mi` pod limit).
   - `otlp_http/openobserve` exporter ships all 3 signals to `http://openobserve-openobserve-standalone.observability.svc.cluster.local:5080/api/default` using `OTLP_AUTH_HEADER` synced from OpenBao (`secret/observability/openobserve`) via ESO.
3. **OpenObserve (`http://openobserve.localhost:8080/`):** Stores logs, metrics, and traces on a `2Gi` PVC in a single Rust binary (`512Mi` memory limit), avoiding multi-gigabyte ELK/Prometheus/Loki/Jaeger stacks.
4. **Inspektor Gadget (`gadget` namespace):** Attaches eBPF programs directly to the Linux kernel via `containerd` (`/run/containerd/containerd.sock`), allowing `kubectl gadget run trace_tcp:v0.58.1 -n netflix-clone` or `trace_dns` / `trace_open` even though Wolfi containers have no interactive debugging tools installed.

---

## 4. Deep Dive Into Key Configuration Files

### A. `Application-Code/Dockerfile` & `nginx.conf`
- **Why `user nobody;` in `nginx.conf`?**
  Wolfi's `nginx-stable` binary compiles with default user `nginx`, but `cgr.dev/chainguard/wolfi-base` only ships with `root` (`0`) and `nobody` (`65534`) in `/etc/passwd`. Without `user nobody;`, NGINX immediately crashes with `nginx: [emerg] getpwnam("nginx") failed`.
- **Why `/tmp/nginx_*` temp paths and `pid /tmp/nginx.pid`?**
  Worker processes drop privileges to `nobody`, which cannot write to `/var/lib/nginx/tmp` owned by `root`. Pointing temp buffers and PID files to `/tmp/` ensures clean execution under `nobody`.

### B. `infra/tofu/` (OpenTofu IaC)
- **`infra/tofu/modules/namespace/`:** Reusable module creating `kubernetes_namespace` with `environment` and `managed-by = "tofu"` labels.
- **`infra/tofu/envs/dev/main.tf`:**
  - Provisions `netflix-clone` namespace via `modules/namespace`.
  - Creates `kubernetes_secret.tmdb_api_key` using `TMDB_V3_API_KEY = var.tmdb_api_key` (never double-`base64encode`d!).
  - Creates `kubernetes_secret.dockerhub_credentials` using a conditional ternary: when `dockerhub_username` and `dockerhub_token` are provided, it writes valid DockerHub `auths`; when omitted (e.g., fresh clone pulling the public `aditya9811/netflix-clone` image), it writes `{ "auths": {} }` so containerd does not send malformed `"auth": "Og=="` (`401 Unauthorized`) headers.
  - Applies `infra/k8s/overlays/local` via `kubectl kustomize | kubectl apply -f -`.
- **`infra/tofu/envs/{staging,prod}/`:** Separate local state roots for `netflix-clone-staging` and `netflix-clone-prod`.

### C. `infra/scripts/bootstrap.sh` (Fresh-Clone Reproducibility)
Anyone who clones this repository on a clean machine with `docker`, `kind`, `kubectl`, `tofu` (or `terraform`), and `helm` can launch everything idempotently:
- **App only (Kind + NGINX Ingress + OpenTofu + Netflix Clone):**
  ```bash
  ./infra/scripts/bootstrap.sh --tmdb-api-key "<your-tmdb-v3-api-key>"
  ```
- **Full production-like platform (App + Headlamp + Gadget + OpenBao + ESO + OpenObserve + OTel):**
  ```bash
  ./infra/scripts/bootstrap.sh --tmdb-api-key "<your-tmdb-v3-api-key>" --with-platform
  ```

---

## 5. Real-World Bugs Encountered & Solutions (Engineering Log)

1. **Double `base64encode` in OpenTofu `kubernetes_secret`:**
   - *Symptom:* TMDB API returned `401` even though a valid key was passed to OpenTofu.
   - *Cause:* Terraform/OpenTofu `kubernetes_secret.data` automatically base64-encodes strings; wrapping `var.tmdb_api_key` in `base64encode()` encoded it twice.
   - *Fix:* Use `TMDB_V3_API_KEY = var.tmdb_api_key`.
2. **Broken `chainguard-dev/setup-apko@v1` in GitHub Actions:**
   - *Symptom:* Workflow failed in `Set up job` before running any step (`404` action not found).
   - *Fix:* Install `apko v1.5.8` directly via `curl` from official `chainguard-dev/apko` GitHub Releases.
3. **DockerHub PAT Scope (`insufficient scopes`):**
   - *Symptom:* `docker/login-action@v3` passed, Wolfi build passed, `docker push` failed with `401 Unauthorized: access token has insufficient scopes`.
   - *Cause:* Token had `Read-only` instead of `Read & Write` (`pull,push`) permission.
4. **Wolfi `nginx-stable` Binary Path & `getpwnam("nginx") failed`:**
   - *Symptom:* `apko` image lacked `/usr/sbin/nginx`, and `wolfi-base` container crashed with `getpwnam("nginx") failed`.
   - *Cause:* Wolfi places NGINX at `/usr/bin/nginx` and `wolfi-base` omits the `nginx` user from `/etc/passwd`.
   - *Fix:* Set `/usr/bin/nginx` in `wolfi-nginx.apko.yaml` and `user nobody;` + `/tmp` temp paths in `nginx.conf`.
5. **ESO v2 CRD API Version (`v1` vs `v1beta1`):**
   - *Cause:* External Secrets Operator `v2.15.0` disables `v1beta1` (`served=false`) and requires `apiVersion: external-secrets.io/v1`.
6. **OTel Collector `v0.184.1` Config Changes:**
   - *Details:* Requires explicit `image.repository`, `kubelet_stats.insecure_skip_verify: true` for kind's self-signed kubelet cert, and `otlp_http` (renamed from deprecated `otlphttp`).
7. **Docker Bridge DNS (`172.19.0.1:53: server misbehaving`) After Host Network Switch:**
   - *Cause:* Docker's embedded DNS inside the kind node became stale after switching host Wi-Fi/DNS (`172.16.16.254`).
   - *Fix:* Restart Docker (`sudo systemctl restart docker && sudo docker start pipecd-lab-control-plane`) from a standard host terminal (not an IDE terminal with `NoNewPrivs`).

---

## 6. Planned Next Step — Cilium + Hubble (eBPF CNI & L7 Policies)

Replacing `kindnet` with **Cilium** on `kind` requires recreating the cluster with `networking.disableDefaultCNI: true` and `kubeProxyMode: "none"` in `infra/kind/cluster-config.yaml`. Because recreating `kind` resets in-cluster PVC/state (OpenBao & PipeCD MySQL/MinIO), this step is scheduled as a planned maintenance window:

1. Update `infra/kind/cluster-config.yaml` with `disableDefaultCNI: true` and `kubeProxyMode: "none"`.
2. Recreate the `kind` cluster (`kind delete cluster --name pipecd-lab && kind create cluster ...`).
3. Install `cilium/cilium` via Helm (`kubeProxyReplacement=true`, `hubble.enabled=true`, `hubble.relay.enabled=true`, `hubble.ui.enabled=true`).
4. Re-run `./infra/scripts/bootstrap.sh --with-platform` (and reinstall PipeCD if using GitOps).
5. Apply an L7 `CiliumNetworkPolicy` restricting `netflix-clone` ingress exclusively to `GET`/`HEAD` requests on port `80` from `ingress-nginx` pods.

---

## 7. Operational Cheat Sheet

| Action | Command / URL |
|---|---|
| **Open Netflix Clone** | `http://netflix-clone.local:8080/` |
| **Open PipeCD UI** | `http://localhost:9090/` |
| **Open Headlamp UI** | `http://headlamp.localhost:8080/` |
| **Get Headlamp Token** | `kubectl create token headlamp-admin -n headlamp --duration=24h` |
| **Open OpenBao UI** | `http://openbao.localhost:8080/` (root token in `~/.openbao-pipecd-lab-init.json`) |
| **Unseal OpenBao After Restart** | `UNSEAL_KEY=$(awk '/"unseal_keys_b64":/{getline; gsub(/[", ]/, ""); print}' ~/.openbao-pipecd-lab-init.json) && kubectl exec -n openbao openbao-0 -- bao operator unseal "$UNSEAL_KEY"` |
| **Open OpenObserve UI** | `http://openobserve.localhost:8080/` (`admin@netflix-clone.local`) |
| **Get OpenObserve Password** | `kubectl get secret openobserve-auth -n observability -o jsonpath='{.data.ZO_ROOT_USER_PASSWORD}' \| base64 -d; echo ""` |
| **Live eBPF TCP Trace** | `kubectl gadget run trace_tcp:v0.58.1 -n netflix-clone` |
| **Validate IaC & Manifests** | `tofu fmt -check -recursive infra/tofu && kubectl kustomize infra/k8s/overlays/local` |

