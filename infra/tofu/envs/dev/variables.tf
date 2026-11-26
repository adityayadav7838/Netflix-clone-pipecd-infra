variable "kubeconfig_path" {
  description = "Path to the kubeconfig file used to authenticate with the Kubernetes cluster."
  type        = string
  default     = "~/.kube/config"
}

variable "kube_context" {
  description = "Kubeconfig context to use for the Kubernetes provider."
  type        = string
  default     = "kind-pipecd-lab"
}

variable "tmdb_api_key" {
  description = "TMDB V3 API key injected at runtime into the netflix-clone pod via a Kubernetes Secret. Never stored in state as plaintext — marked sensitive."
  type        = string
  sensitive   = true
  default     = ""
}

variable "dockerhub_username" {
  description = "DockerHub username used to create the dockerhub-credentials imagePullSecret."
  type        = string
  default     = ""
}

variable "dockerhub_token" {
  description = "DockerHub access token used to create the dockerhub-credentials imagePullSecret. Never stored in state as plaintext — marked sensitive."
  type        = string
  sensitive   = true
  default     = ""
}

variable "dockerhub_email" {
  description = "DockerHub account email associated with the credentials."
  type        = string
  default     = ""
}
