output "cluster_id" {
  description = "ID кластера"
  value       = yandex_kubernetes_cluster.main.id
}

output "cluster_endpoint" {
  description = "Внешний адрес API-сервера"
  value       = yandex_kubernetes_cluster.main.master[0].external_v4_endpoint
}

output "registry_id" {
  description = "ID Container Registry"
  value       = yandex_container_registry.main.id
}

output "registry_url" {
  description = "Адрес реестра для docker push"
  value       = "cr.yandex/${yandex_container_registry.main.id}"
}

output "subnets" {
  description = "Подсети по зонам"
  value       = { for k, s in yandex_vpc_subnet.subnet : k => { id = s.id, zone = s.zone, cidr = s.v4_cidr_blocks[0] } }
}

output "kubectl_command" {
  description = "Команда получения kubeconfig"
  value       = "yc managed-kubernetes cluster get-credentials ${yandex_kubernetes_cluster.main.id} --external --force"
}
