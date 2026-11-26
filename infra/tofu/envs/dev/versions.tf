terraform {
  required_version = ">= 1.7" # OpenTofu 1.7+

  backend "local" {
    path = "terraform.tfstate"
  }

  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.31"
    }
    null = {
      source  = "hashicorp/null"
      version = "~> 3.2"
    }
  }
}

# Authenticate using local kubeconfig — no cloud credentials required.
# Run: tofu init && tofu plan && tofu apply
provider "kubernetes" {
  config_path    = var.kubeconfig_path
  config_context = var.kube_context
}
