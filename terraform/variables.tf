variable "namespace" {
  description = "Kubernetes namespace the pipeline deploys into."
  type        = string
  default     = "drydock"
}

variable "app_name" {
  description = "Application name, used for labels."
  type        = string
  default     = "drydock"
}

variable "kubeconfig_path" {
  description = "Path to the kubeconfig. `~` is expanded, so the default is fine."
  type        = string
  default     = "~/.kube/config"
}
