terraform {
  required_version = ">= 1.6.0"

  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.31"
    }
  }

  # State is local on purpose: this provisions one namespace in a cluster that
  # is recreated with `k3d cluster delete`. For anything shared, add an S3 or
  # Kubernetes backend.
}

provider "kubernetes" {
  # Terraform does not expand "~" in this attribute - the original
  # `config_path = "~/.kube/config"` fails with "no such file or directory"
  # because the literal string is passed through. pathexpand fixes it.
  config_path = pathexpand(var.kubeconfig_path)
}

resource "kubernetes_namespace_v1" "app" {
  metadata {
    name = var.namespace

    labels = {
      "app.kubernetes.io/name"       = var.app_name
      "app.kubernetes.io/part-of"    = var.app_name
      "app.kubernetes.io/managed-by" = "terraform"
    }
  }
}
