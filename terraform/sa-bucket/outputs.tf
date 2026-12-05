output "sa_id" {
  description = "ID сервисного аккаунта"
  value       = yandex_iam_service_account.terraform.id
}

output "access_key" {
  description = "Access key для S3-backend"
  value       = yandex_iam_service_account_static_access_key.terraform.access_key
  sensitive   = true
}

output "secret_key" {
  description = "Secret key для S3-backend"
  value       = yandex_iam_service_account_static_access_key.terraform.secret_key
  sensitive   = true
}

output "bucket" {
  description = "Имя бакета со стейтом"
  value       = yandex_storage_bucket.state.bucket
}

output "env_hint" {
  description = "Что экспортировать для backend"
  value       = "export AWS_ACCESS_KEY_ID=$(terraform output -raw access_key) AWS_SECRET_ACCESS_KEY=$(terraform output -raw secret_key)"
}
