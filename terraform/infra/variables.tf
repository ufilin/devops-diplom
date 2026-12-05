variable "cloud_id" {
  description = "ID облака"
  type        = string
}

variable "folder_id" {
  description = "ID каталога"
  type        = string
}

variable "zone" {
  description = "Зона по умолчанию"
  type        = string
  default     = "ru-central1-a"
}

variable "prefix" {
  description = "Префикс имён ресурсов"
  type        = string
  default     = "diplom"
}

variable "k8s_version" {
  description = "Версия Kubernetes для мастера и нод"
  type        = string
  default     = "1.31"
}

variable "node_count" {
  description = "Количество нод в группе"
  type        = number
  default     = 3
}

variable "node_cores" {
  description = "vCPU на ноду"
  type        = number
  default     = 2
}

variable "node_memory" {
  description = "RAM на ноду, ГБ"
  type        = number
  default     = 4
}

variable "node_core_fraction" {
  description = "Гарантированная доля CPU, %"
  type        = number
  default     = 20
}

variable "node_disk_size" {
  description = "Размер загрузочного диска, ГБ (минимум 64)"
  type        = number
  default     = 64
}
