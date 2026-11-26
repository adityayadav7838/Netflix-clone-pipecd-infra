# Design Document: Netflix Clone Production Upgrade

## Overview

This document describes the design for upgrading the existing Netflix Clone PipeCD infrastructure to a production-like on-premises setup. The upgrade targets six areas: kind cluster host port mappings, DockerHub registry integration, GitHub Actions CI, OpenTofu migration, nginx-ingress-controller, and resource limits with health probes. All components remain fully on-premises — no cloud provider is required.

---

## Architecture

```mermaid
graph TD
    subgraph Developer Machine
        A[git push to main] --> B[GitHub Actions CI]
        B -->|docker build + push| C[DockerHub\nadityayadav7838/netflix-clone]
        B -->|update kustomization.yaml image tag| D[Git commit back to main]
        D --> E[Piped Agent\npipecd namespace]
        E -->|detects manifest change| F[PipeCD Server]
        F -->|kubectl apply kustomize overlay| G[netflix-clone namespace]
    end

    subgraph kind Cluster - extraPortMappings
        G --> H[Deployment\nDockerHub image]
        G --> I[ClusterIP Service]
        G --> J[Ingress\nnetflix-clone.local]
        J --> K[nginx-ingress-controller]
        K --> I
        I --> H
    end

    subgraph Host
        L[localhost:8080] -->|extraPortMapping| K
        M[http://netflix-clone.local] -->|/etc/hosts 127.0.0.1| L
    end

    subgraph OpenTofu
        N[infra/tofu/envs/dev] -->|tofu apply| G
    end
```

---

## Components and Interfaces

### 1. Updated Repository Directory Layout

```
.
├── Application-Code/
│   ├── Dockerfile
│   └── entrypoint.sh
├── infra/
│   ├── kind/
│   │   └── cluster-config.yaml        # kind cluster with extraPortMappings
│   ├── tofu/                          # renamed from terraform/
│   │   ├── modules/
│   │   │   └── namespace/
│   │   └── envs/
│   │       ├── dev/
│   │       ├── staging/
│   │       └── prod/
│   ├── k8s/
│   │   ├── base/
│   │   │   ├── namespace.yaml
│   │   │   ├── deployment.yaml        # updated: DockerHub image, limits, probes
│   │   │   ├── service.yaml           # updated: ClusterIP
│   │   │   ├── ingress.yaml           # new
│   │   │   └── kustomization.yaml
│   │   └── overlays/
│   │       ├── local/
│   │       │   ├── kustomization.yaml # image tag auto-updated by CI
│   │       │   └── .pipe.yaml
│   │       ├── staging/
│   │       └── prod/
│   └── scripts/
│       └── build-and-load.sh          # updated: push to DockerHub
└── .github/
    └── workflows/
        └── ci.yaml                    # GitHub Actions CI pipeline
```

---

### 2. kind Cluster Configuration

**File:** `infra/kind/cluster-config.yaml`

```yaml
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
nodes:
  - role: control-plane
    extraPortMappings:
      - containerPort: 80        # nginx-ingress-controller NodePort
        hostPort: 8080
        protocol: TCP
      - containerPort: 30236     # PipeCD UI NodePort
        hostPort: 9090
        protocol: TCP
```

> **Design decision:** Map port 80 (ingress controller) to host 8080 rather than NodePort 30080. This aligns with nginx-ingress-controller's default NodePort behavior and eliminates the need to configure a custom NodePort.

Create cluster:
```bash
sudo kind create cluster --name pipecd-lab --config infra/kind/cluster-config.yaml
```

---

### 3. DockerHub Integration

**Image naming:** `adityayadav7838/netflix-clone:<tag>`

Tags produced per CI run:
- `latest` — always points to the most recent build
- `<git-sha>` (7 chars) — immutable, used in kustomization.yaml for GitOps

**imagePullSecret:** A Kubernetes Secret named `dockerhub-credentials` in the `netflix-clone` namespace, created once via:

```bash
kubectl create secret docker-registry dockerhub-credentials \
  --docker-username=adityayadav7838 \
  --docker-password=<token> \
  --docker-email=<email> \
  -n netflix-clone
```

This secret is never committed to Git. It is created manually once after cluster setup (or via OpenTofu).

**Updated deployment.yaml** references:
```yaml
image: adityayadav7838/netflix-clone:latest
imagePullPolicy: Always
imagePullSecrets:
  - name: dockerhub-credentials
```

---

### 4. GitHub Actions CI Pipeline

**File:** `.github/workflows/ci.yaml`

Trigger: `push` to `main` branch, paths: `Application-Code/**`

Steps:
1. Checkout repo
2. Set up Docker Buildx
3. Log in to DockerHub using `DOCKERHUB_USERNAME` and `DOCKERHUB_TOKEN` secrets
4. Build and push image tagged `latest` and `${{ github.sha | slice(0,7) }}`
5. Update `infra/k8s/overlays/local/kustomization.yaml` image tag to the new SHA tag
6. Commit and push the kustomization change back to `main`

> **Design decision:** The CI pipeline commits the image tag update directly to `main`. This triggers Piped to detect a manifest change and run a new PipeCD deployment pipeline automatically — closing the full GitOps loop without any manual intervention.

GitHub Actions secrets required:
- `DOCKERHUB_USERNAME`
- `DOCKERHUB_TOKEN`
- `TMDB_V3_API_KEY` (for build arg — but since we use envsubst at runtime, this can be omitted; the placeholder is baked in at build time)

---

### 5. OpenTofu Migration

**Change:** Rename `infra/terraform/` → `infra/tofu/`. No HCL changes needed.

**versions.tf update:**
```hcl
terraform {
  required_version = ">= 1.7"   # OpenTofu 1.7+
  ...
}
```

All commands change from `terraform` → `tofu`:
```bash
tofu init
tofu plan
tofu apply
```

> **Design decision:** OpenTofu is a drop-in replacement. No provider changes, no state migration needed. The `required_version` bump to `>= 1.7` ensures compatibility with OpenTofu's versioning scheme.

---

### 6. nginx-ingress-controller

Deploy using the official kind-compatible static manifests:

```bash
sudo kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/main/deploy/static/provider/kind/deploy.yaml
```

**Ingress resource** (`infra/k8s/base/ingress.yaml`):
```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: netflix-clone
  annotations:
    nginx.ingress.kubernetes.io/rewrite-target: /
spec:
  ingressClassName: nginx
  rules:
    - host: netflix-clone.local
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: netflix-clone
                port:
                  number: 80
```

**Service** changes from `NodePort` to `ClusterIP` — the ingress controller handles external traffic routing.

**Developer /etc/hosts entry:**
```
127.0.0.1 netflix-clone.local
```

After this, `http://netflix-clone.local` works directly in the browser.

---

### 7. Resource Limits and Health Probes

Added to `infra/k8s/base/deployment.yaml`:

```yaml
resources:
  requests:
    cpu: 50m
    memory: 64Mi
  limits:
    cpu: 200m
    memory: 128Mi
livenessProbe:
  httpGet:
    path: /
    port: 80
  initialDelaySeconds: 10
  periodSeconds: 15
  failureThreshold: 3
readinessProbe:
  httpGet:
    path: /
    port: 80
  initialDelaySeconds: 5
  periodSeconds: 10
```

---

## Data Models

### GitHub Actions Secrets

| Secret | Purpose |
|---|---|
| `DOCKERHUB_USERNAME` | DockerHub login username |
| `DOCKERHUB_TOKEN` | DockerHub access token (not password) |

### Kubernetes Secrets (never in Git)

| Secret | Namespace | Purpose |
|---|---|---|
| `tmdb-api-key` | `netflix-clone` | TMDB V3 API key (runtime env var) |
| `dockerhub-credentials` | `netflix-clone` | imagePullSecret for DockerHub |

---

## Error Handling

| Scenario | Handling |
|---|---|
| DockerHub push fails in CI | Workflow exits non-zero; kustomization not updated; no broken deploy |
| imagePullSecret missing | Pod stays in `ImagePullBackOff`; create secret manually |
| nginx-ingress-controller not running | Ingress returns 404; check ingress-nginx namespace pods |
| `/etc/hosts` entry missing | Browser can't resolve `netflix-clone.local`; add entry manually |
| OpenTofu version mismatch | `tofu init` fails with version error; install OpenTofu >= 1.7 |
| Liveness probe fails 3x | Kubernetes restarts container automatically |

---

## Testing Strategy

### Validation steps per component

- **kind cluster:** `curl http://localhost:8080` returns nginx response
- **DockerHub:** `docker pull adityayadav7838/netflix-clone:latest` succeeds
- **GitHub Actions:** Push to `main` → workflow passes → kustomization.yaml updated in repo
- **OpenTofu:** `tofu validate && tofu plan` in each env root
- **Ingress:** `curl -H "Host: netflix-clone.local" http://localhost:8080` returns 200
- **Probes:** `kubectl describe pod -n netflix-clone` shows probe passing

### End-to-end flow

1. Push app code change to `main`
2. GitHub Actions builds and pushes new image to DockerHub
3. CI commits updated image tag to `kustomization.yaml`
4. Piped detects manifest change, triggers PipeCD pipeline
5. PipeCD runs canary → wait approval → primary rollout
6. `http://netflix-clone.local` shows updated app
