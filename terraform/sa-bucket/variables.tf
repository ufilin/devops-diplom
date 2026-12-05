variable "cloud_id" {
  description = "ID облака в Yandex Cloud"
  type        = string
}

variable "folder_id" {
  description = "ID каталога, где создаются ресурсы"
  type        = string
}

variable "zone" {
  description = "Зона доступности по умолчанию"
  type        = string
  default     = "ru-central1-a"
}

variable "sa_name" {
  description = "Имя сервисного аккаунта для Terraform"
  type        = string
  default     = "diplom-terraform"
}

variable "state_bucket_name" {
  description = "Имя S3-бакета для хранения стейта Terraform (глобально уникальное)"
  type        = string
  default     = "diplom-tfstate-ufilin"
}
