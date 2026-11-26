terraform {
  required_version = ">= 1.7" # OpenTofu 1.7+

  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.31"
    }
  }
}
