# Бутстрап: сервисный аккаунт, права и бакет для стейта.
# Применяется один раз руками, до перехода на S3-backend в папке infra.

resource "yandex_iam_service_account" "terraform" {
  folder_id   = var.folder_id
  name        = var.sa_name
  description = "Сервисный аккаунт для управления инфраструктурой диплома"
}

# editor покрывает VPC, Compute, Managed Kubernetes, Object Storage и Container Registry.
# Это не суперпользователь (не admin), но права достаточно широкие — осознанно.
resource "yandex_resourcemanager_folder_iam_member" "terraform_editor" {
  folder_id = var.folder_id
  role      = "editor"
  member    = "serviceAccount:${yandex_iam_service_account.terraform.id}"
}

# Отдельно storage.admin: editor не даёт прав на versioning и lifecycle бакета.
resource "yandex_resourcemanager_folder_iam_member" "terraform_storage_admin" {
  folder_id = var.folder_id
  role      = "storage.admin"
  member    = "serviceAccount:${yandex_iam_service_account.terraform.id}"
}

resource "yandex_resourcemanager_folder_iam_member" "terraform_sa_user" {
  folder_id = var.folder_id
  role      = "iam.serviceAccounts.user"
  member    = "serviceAccount:${yandex_iam_service_account.terraform.id}"
}

# Статический ключ — им Terraform ходит в S3-бакет со стейтом.
resource "yandex_iam_service_account_static_access_key" "terraform" {
  service_account_id = yandex_iam_service_account.terraform.id
  description        = "Static key for Terraform S3 backend"

  depends_on = [yandex_resourcemanager_folder_iam_member.terraform_editor]
}

resource "yandex_storage_bucket" "state" {
  bucket     = var.state_bucket_name
  access_key = yandex_iam_service_account_static_access_key.terraform.access_key
  secret_key = yandex_iam_service_account_static_access_key.terraform.secret_key

  # Защита от случайного удаления стейта
  force_destroy = false

  versioning {
    enabled = true
  }

  lifecycle_rule {
    id      = "keep-old-versions"
    enabled = true
    noncurrent_version_expiration {
      days = 30
    }
  }
}
