output "namespace" {
  description = "Namespace created by this configuration."
  value       = kubernetes_namespace_v1.app.metadata[0].name
}

output "kubeconfig_used" {
  description = "Resolved kubeconfig path, useful when a build says 'no such file'."
  value       = pathexpand(var.kubeconfig_path)
}
