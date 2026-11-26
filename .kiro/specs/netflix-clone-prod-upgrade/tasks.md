# Implementation Plan

- [x] 1. Create kind cluster config with host port mappings
  - Write `infra/kind/cluster-config.yaml` with `extraPortMappings` for ports 80→8080 and 30236→9090
  - _Requirements: 1.1, 1.4_

- [x] 2. Migrate Terraform to OpenTofu
- [x] 2.1 Rename directory and update version constraints
  - Copy `infra/terraform/` to `infra/tofu/` with identical HCL
  - Update `required_version` to `>= 1.7` in all `versions.tf` files
  - Update inline comments to reference `tofu` commands
  - _Requirements: 4.1, 4.2, 4.4_

- [x] 2.2 Validate OpenTofu modules
  - Run `tofu init` and `tofu validate` in each env root
  - _Requirements: 4.3_

- [x] 3. Update Kubernetes manifests for production-like setup
- [x] 3.1 Update deployment.yaml with DockerHub image, resource limits, and health probes
  - Change image to `adityayadav7838/netflix-clone:latest`
  - Set `imagePullPolicy: Always`
  - Add `imagePullSecrets` referencing `dockerhub-credentials`
  - Add resource requests/limits (cpu: 50m/200m, memory: 64Mi/128Mi)
  - Add liveness probe (HTTP GET `/` port 80, delay 10s, period 15s, failureThreshold 3)
  - Add readiness probe (HTTP GET `/` port 80, delay 5s, period 10s)
  - _Requirements: 2.2, 2.3, 6.1, 6.2, 6.3, 6.4_

- [x] 3.2 Update service.yaml from NodePort to ClusterIP
  - Change `type: NodePort` to `type: ClusterIP`
  - Remove `nodePort: 30080` field
  - _Requirements: 5.4_

- [x] 3.3 Create ingress.yaml
  - Write `infra/k8s/base/ingress.yaml` with `ingressClassName: nginx`, host `netflix-clone.local`, path `/` routing to `netflix-clone` service port 80
  - Add `ingress.yaml` to `infra/k8s/base/kustomization.yaml` resources
  - _Requirements: 5.2, 5.3_

- [x] 4. Update build-and-load script for DockerHub push
  - Add `--dockerhub-username` and `--dockerhub-password` flags
  - Add `docker login` step before push
  - Add `docker push` step tagging as `latest` and `<git-sha>`
  - Remove `kind load docker-image` step (no longer needed with registry)
  - Add validation that exits with error if credentials not provided
  - _Requirements: 2.1, 2.5_

- [x] 5. Create GitHub Actions CI workflow
- [x] 5.1 Write CI workflow file
  - Create `.github/workflows/ci.yaml` triggering on push to `main` for `Application-Code/**` changes
  - Add steps: checkout, Docker Buildx setup, DockerHub login, build and push image tagged `latest` and short SHA
  - _Requirements: 3.1, 3.2, 3.3, 3.5_

- [x] 5.2 Add kustomization image tag update step
  - Add step to update `infra/k8s/overlays/local/kustomization.yaml` `images:` tag to the new SHA
  - Add step to commit and push the updated kustomization back to `main`
  - _Requirements: 3.4_

- [x] 6. Wire everything together
  - Update `infra/tofu/envs/dev/main.tf` to also create `dockerhub-credentials` imagePullSecret resource
  - Ensure `tofu apply` creates namespace + tmdb secret + dockerhub imagePullSecret in one command
  - _Requirements: 2.3, 2.4_
