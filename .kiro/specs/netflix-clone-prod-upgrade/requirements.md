# Requirements Document

## Introduction

This feature upgrades the existing Netflix Clone PipeCD infrastructure from a basic local-only setup to a production-like on-premises setup. The upgrade includes: DockerHub image registry integration (eliminating `kind load`), kind cluster recreation with host port mappings (eliminating `kubectl port-forward`), migration from Terraform to OpenTofu, a GitHub Actions CI pipeline for automated image build and push, nginx-ingress-controller for HTTP routing, Kubernetes resource limits and health probes, and full Gangsta AI harness governance. All components remain on-premises — no cloud provider credentials are required beyond a DockerHub account.

## Glossary

- **Application**: The Netflix Clone React SPA built from `Application-Code/` using Vite, served by NGINX inside a Docker container.
- **kind**: Kubernetes-in-Docker — a local Kubernetes cluster tool used as the target runtime.
- **PipeCD**: An open-source GitOps continuous delivery platform running in the `pipecd` namespace on the kind cluster.
- **Piped**: The PipeCD agent running inside the cluster that watches Git repositories and executes deployments.
- **OpenTofu**: An open-source fork of Terraform, drop-in compatible with HCL, used to provision Kubernetes infrastructure.
- **DockerHub**: A public container image registry used to store and pull the `netflix-clone` image.
- **GitHub Actions**: A CI platform used to automate building and pushing the Docker image to DockerHub on every push to `main`.
- **nginx-ingress-controller**: A Kubernetes Ingress controller that routes HTTP traffic into the cluster using nginx.
- **Ingress**: A Kubernetes resource that defines HTTP routing rules, managed by the nginx-ingress-controller.
- **imagePullSecret**: A Kubernetes Secret containing DockerHub credentials, referenced by the Deployment to pull private or rate-limited images.
- **extraPortMappings**: A kind cluster configuration that maps container ports to host ports, enabling `localhost` access without port-forward.
- **Resource limits**: Kubernetes container CPU and memory constraints that prevent a pod from consuming more than its allocated share.
- **Liveness probe**: A Kubernetes health check that restarts a container if it becomes unresponsive.
- **Readiness probe**: A Kubernetes health check that removes a pod from service until it is ready to accept traffic.
- **Gangsta**: An AI agentic skills framework providing structured spec-driven development phases and Omerta governance laws.
- **terraform-skill**: An AI skill that governs Terraform/OpenTofu authoring with a diagnose-first Response Contract pattern.

---

## Requirements

### Requirement 1: kind Cluster with Host Port Mappings

**User Story:** As a platform engineer, I want the kind cluster configured with host port mappings so that the Netflix Clone UI and PipeCD UI are accessible directly at `localhost` without running `kubectl port-forward`.

#### Acceptance Criteria

1. THE kind cluster SHALL be created with `extraPortMappings` that map container port `30080` to host port `8080` and container port `30236` to host port `9090`.
2. WHEN the kind cluster is running, THE Application SHALL be accessible at `http://localhost:8080` from the developer's browser without any additional commands.
3. WHEN the kind cluster is running, THE PipeCD UI SHALL be accessible at `http://localhost:9090` from the developer's browser without any additional commands.
4. THE cluster creation configuration SHALL be stored as `infra/kind/cluster-config.yaml` in the repository for reproducibility.

---

### Requirement 2: DockerHub Image Registry Integration

**User Story:** As a platform engineer, I want the Netflix Clone image pushed to DockerHub so that the cluster pulls it from a registry instead of requiring `kind load docker-image`.

#### Acceptance Criteria

1. THE build-and-load script SHALL be updated to build and push the image to DockerHub as `<dockerhub-username>/netflix-clone:latest` and `<dockerhub-username>/netflix-clone:<git-sha>`.
2. THE Kubernetes Deployment SHALL reference the DockerHub image tag instead of `netflix-clone:local`, with `imagePullPolicy: Always`.
3. THE Deployment SHALL reference an `imagePullSecret` named `dockerhub-credentials` to authenticate with DockerHub.
4. WHEN the image is pushed to DockerHub, THE Piped agent SHALL be able to pull it without requiring `kind load docker-image`.
5. IF DockerHub credentials are not provided, THEN THE build script SHALL exit with a clear error message before attempting to push.

---

### Requirement 3: GitHub Actions CI Pipeline

**User Story:** As a platform engineer, I want a GitHub Actions workflow that automatically builds and pushes the Docker image to DockerHub on every push to `main` so that PipeCD always has a fresh image to deploy.

#### Acceptance Criteria

1. THE GitHub Actions workflow SHALL trigger on every push to the `main` branch.
2. WHEN triggered, THE workflow SHALL build the Docker image using `Application-Code/Dockerfile` with `TMDB_V3_API_KEY` injected from a GitHub Actions secret.
3. THE workflow SHALL push the image to DockerHub tagged as both `latest` and the short Git SHA.
4. THE workflow SHALL update the image tag in `infra/k8s/overlays/local/kustomization.yaml` to the new Git SHA tag and commit the change back to `main`.
5. IF the Docker build fails, THEN THE workflow SHALL exit with a non-zero status and not push any image to DockerHub.

---

### Requirement 4: OpenTofu Migration

**User Story:** As a platform engineer, I want the infrastructure managed by OpenTofu instead of Terraform so that the project uses the open-source community fork.

#### Acceptance Criteria

1. THE `infra/terraform/` directory SHALL be renamed to `infra/tofu/` and all HCL files SHALL remain syntactically identical.
2. THE `versions.tf` files SHALL update the required version constraint to `>= 1.7` (minimum OpenTofu version with full Terraform HCL compatibility).
3. WHEN `tofu apply` is run in any environment root, THE kubernetes provider SHALL authenticate using the local kubeconfig without cloud credentials.
4. THE `README` or inline comments SHALL reference `tofu` commands instead of `terraform` commands.

---

### Requirement 5: nginx-ingress-controller and Ingress Resource

**User Story:** As a platform engineer, I want an nginx-ingress-controller and Ingress resource so that HTTP traffic is routed to the Application through a proper ingress layer instead of directly via NodePort.

#### Acceptance Criteria

1. THE nginx-ingress-controller SHALL be deployed to the kind cluster using its official Helm chart or static manifests.
2. THE Application SHALL be exposed via a Kubernetes `Ingress` resource with host `netflix-clone.local` routing to the `netflix-clone` Service on port `80`.
3. WHEN a developer adds `127.0.0.1 netflix-clone.local` to `/etc/hosts`, THE Application SHALL be accessible at `http://netflix-clone.local` from the browser.
4. THE `Service` type SHALL be changed from `NodePort` to `ClusterIP` once ingress is in place.

---

### Requirement 6: Resource Limits and Health Probes

**User Story:** As a platform engineer, I want CPU/memory limits and liveness/readiness probes on the Deployment so that the Application behaves predictably under load and recovers automatically from failures.

#### Acceptance Criteria

1. THE Deployment SHALL define resource requests of `cpu: 50m, memory: 64Mi` and limits of `cpu: 200m, memory: 128Mi` on the `netflix-clone` container.
2. THE Deployment SHALL define a liveness probe that performs an HTTP GET on `/` at port `80` with `initialDelaySeconds: 10`, `periodSeconds: 15`.
3. THE Deployment SHALL define a readiness probe that performs an HTTP GET on `/` at port `80` with `initialDelaySeconds: 5`, `periodSeconds: 10`.
4. IF the liveness probe fails 3 consecutive times, THEN THE Kubernetes runtime SHALL restart the container automatically.
