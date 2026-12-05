terraform {
  required_version = ">= 1.9.0"

  required_providers {
    yandex = {
      source  = "yandex-cloud/yandex"
      version = ">= 0.130"
    }
  }
}

# Авторизация: IAM-токен пользователя через переменную окружения YC_TOKEN
# (получить: yc iam create-token). cloud_id/folder_id можно задать переменными
# окружения YC_CLOUD_ID / YC_FOLDER_ID либо через terraform.tfvars.
provider "yandex" {
  cloud_id  = var.cloud_id
  folder_id = var.folder_id
  zone      = var.zone
}
