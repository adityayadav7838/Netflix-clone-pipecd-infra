module "namespace" {
  source = "../../modules/namespace"

  namespace_name = "netflix-clone"
  environment    = "dev"
}

resource "kubernetes_secret" "tmdb_api_key" {
  metadata {
    name      = "tmdb-api-key"
    namespace = module.namespace.namespace_name
  }

  data = {
    TMDB_V3_API_KEY = var.tmdb_api_key
  }

  type = "Opaque"
}

resource "kubernetes_secret" "dockerhub_credentials" {
  metadata {
    name      = "dockerhub-credentials"
    namespace = module.namespace.namespace_name
  }

  type = "kubernetes.io/dockerconfigjson"

  data = {
    ".dockerconfigjson" = jsonencode({
      auths = (var.dockerhub_username != "" && var.dockerhub_token != "") ? {
        "https://index.docker.io/v1/" = {
          username = var.dockerhub_username
          password = var.dockerhub_token
          email    = var.dockerhub_email
          auth     = base64encode("${var.dockerhub_username}:${var.dockerhub_token}")
        }
      } : {}
    })
  }
}

resource "null_resource" "apply_manifests" {
  depends_on = [
    module.namespace,
    kubernetes_secret.tmdb_api_key,
    kubernetes_secret.dockerhub_credentials,
  ]

  triggers = {
    always_run = timestamp()
  }

  provisioner "local-exec" {
    # Run: tofu apply
    command = "kubectl kustomize ${abspath("${path.root}/../../../k8s/overlays/local")} | kubectl apply -f -"
  }
}
