# Сервисные аккаунты кластера и нод — отдельно от терраформовского.
resource "yandex_iam_service_account" "k8s_cluster" {
  folder_id = var.folder_id
  name      = "${var.prefix}-k8s-cluster"
}

resource "yandex_resourcemanager_folder_iam_member" "k8s_cluster_editor" {
  folder_id = var.folder_id
  role      = "editor"
  member    = "serviceAccount:${yandex_iam_service_account.k8s_cluster.id}"
}

resource "yandex_iam_service_account" "k8s_nodes" {
  folder_id = var.folder_id
  name      = "${var.prefix}-k8s-nodes"
}

resource "yandex_resourcemanager_folder_iam_member" "k8s_nodes_puller" {
  folder_id = var.folder_id
  role      = "container-registry.images.puller"
  member    = "serviceAccount:${yandex_iam_service_account.k8s_nodes.id}"
}

resource "yandex_resourcemanager_folder_iam_member" "k8s_nodes_monitoring" {
  folder_id = var.folder_id
  role      = "monitoring.editor"
  member    = "serviceAccount:${yandex_iam_service_account.k8s_nodes.id}"
}

# Региональный мастер: три инстанса в трёх зонах, без отказоустойчивого SLA.
resource "yandex_kubernetes_cluster" "main" {
  name        = "${var.prefix}-k8s"
  description = "Managed Kubernetes для дипломного проекта"
  network_id  = yandex_vpc_network.main.id

  master {
    version   = var.k8s_version
    public_ip = true

    regional {
      region = "ru-central1"

      dynamic "location" {
        for_each = yandex_vpc_subnet.subnet
        content {
          zone      = location.value.zone
          subnet_id = location.value.id
        }
      }
    }

    maintenance_policy {
      auto_upgrade = true

      maintenance_window {
        day        = "sunday"
        start_time = "03:00"
        duration   = "2h"
      }
    }
  }

  service_account_id      = yandex_iam_service_account.k8s_cluster.id
  node_service_account_id = yandex_iam_service_account.k8s_nodes.id

  release_channel = "REGULAR"

  depends_on = [
    yandex_resourcemanager_folder_iam_member.k8s_cluster_editor,
    yandex_resourcemanager_folder_iam_member.k8s_nodes_puller,
    yandex_resourcemanager_folder_iam_member.k8s_nodes_monitoring,
  ]
}

# Ноды размещаем только в зонах, где хватает квоты на диск (a и d).
# Зона e закрыта для увеличения квот, поэтому там живёт только мастер.
locals {
  node_subnets = { for k, s in yandex_vpc_subnet.subnet : k => s if k == "a" }
}

resource "yandex_kubernetes_node_group" "main" {
  cluster_id = yandex_kubernetes_cluster.main.id
  name       = "${var.prefix}-nodes"
  version    = var.k8s_version

  instance_template {
    platform_id = "standard-v3"

    network_interface {
      nat        = true
      subnet_ids = [for s in local.node_subnets : s.id]
    }

    resources {
      cores         = var.node_cores
      memory        = var.node_memory
      core_fraction = var.node_core_fraction
    }

    boot_disk {
      type = "network-hdd"
      size = var.node_disk_size
    }

    scheduling_policy {
      preemptible = true
    }

    container_runtime {
      type = "containerd"
    }
  }

  scale_policy {
    fixed_scale {
      size = var.node_count
    }
  }

  allocation_policy {
    dynamic "location" {
      for_each = local.node_subnets
      content {
        zone = location.value.zone
      }
    }
  }

  maintenance_policy {
    auto_upgrade = true
    auto_repair  = true
  }
}
