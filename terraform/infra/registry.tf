resource "yandex_container_registry" "main" {
  name      = "${var.prefix}-registry"
  folder_id = var.folder_id
}
