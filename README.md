# Netflix Clone — Production-Grade Kubernetes & GitOps Infrastructure

A full on-premises, production-like Kubernetes platform for the **Netflix Clone React/Vite SPA**, running on **kind** with **OpenTofu**, **Kustomize**, **NGINX Ingress**, **PipeCD** GitOps, **Wolfi + apko + werf** container supply chain, **OpenBao + External Secrets Operator**, **Inspektor Gadget**, **OpenTelemetry + OpenObserve**, and **Headlamp**.

---

## Quick Start (Fresh Clone)

### Prerequisites
- `docker`, `kind`, `kubectl`, `tofu` (OpenTofu `>= 1.7` or `terraform`), `helm` (required only for `--with-platform`)

### Option 1: App Only (Kind + Ingress + OpenTofu + Kustomize)
```bash
./infra/scripts/bootstrap.sh --tmdb-api-key "<your-tmdb-v3-api-key>"
echo "127.0.0.1 netflix-clone.local" | sudo tee -a /etc/hosts
```
Open **`http://netflix-clone.local:8080/`**.

### Option 2: Full Platform Stack (App + Headlamp + Gadget + OpenBao + ESO + OpenObserve + OTel)
```bash
./infra/scripts/bootstrap.sh --tmdb-api-key "<your-tmdb-v3-api-key>" --with-platform
```
- **Netflix Clone App:** `http://netflix-clone.local:8080/`
- **Headlamp UI:** `http://headlamp.localhost:8080/`
- **OpenBao UI:** `http://openbao.localhost:8080/`
- **OpenObserve UI:** `http://openobserve.localhost:8080/`

---

## Repository Layout

```text
.
├── .github/workflows/
│   ├── ci.yaml                         # Wolfi Docker build + apko SPDX SBOM + immutable SHA bump
│   └── infra-validate.yml              # OpenTofu fmt/validate + Kustomize overlay checks
├── .kiro/                              # Spec-driven governance & steering (.kiro/steering/gangsta-infra.md)
├── Application-Code/                   # React/Vite SPA, Wolfi Dockerfile, nginx.conf, entrypoint.sh
├── Architecture-Flowchart/             # Interactive HTML architecture explorer
├── docs/                               # Deep-dive MD + DOCX architecture & runbook guides
├── infra/
│   ├── apko/                           # Declarative Wolfi OCI image & SBOM config
│   ├── kind/                           # kind cluster config (host ports 8080 & 9090)
│   ├── tofu/                           # OpenTofu modules & envs (dev, staging, prod)
│   ├── k8s/
│   │   ├── base/                       # Environment-agnostic K8s manifests
│   │   ├── overlays/{local,staging,prod}/ # Kustomize overlays (local watched by PipeCD)
│   │   └── platform/                   # Helm values & CRs (headlamp, gadget, openbao, eso, observability)
│   └── scripts/
│       ├── bootstrap.sh                # 1-command local environment bootstrap
│       └── build-and-load.sh           # Manual DockerHub build & push helper
└── werf.yaml                           # werf content-digest build definition
```

---

## Documentation
- Full Architecture & Scratch-to-End Notes: [docs/NETFLIX_CLONE_INFRA_COMPLETE_NOTES.md](docs/NETFLIX_CLONE_INFRA_COMPLETE_NOTES.md) & [docs/NETFLIX_CLONE_INFRA_COMPLETE_NOTES.docx](docs/NETFLIX_CLONE_INFRA_COMPLETE_NOTES.docx)
- Step-by-Step Upgrade Runbook: [docs/PROD_UPGRADE_STEP_BY_STEP_GUIDE.md](docs/PROD_UPGRADE_STEP_BY_STEP_GUIDE.md) & [docs/PROD_UPGRADE_STEP_BY_STEP_GUIDE.docx](docs/PROD_UPGRADE_STEP_BY_STEP_GUIDE.docx)

