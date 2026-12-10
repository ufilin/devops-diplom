# Три подсети по зонам: a, d, e. Ноды кластера живут только в зоне a.
resource "yandex_vpc_network" "main" {
  name        = "${var.prefix}-net"
  description = "Diplom network in Yandex Cloud"
}

resource "yandex_vpc_subnet" "subnet" {
  for_each = {
    a = "10.10.1.0/24"
    d = "10.10.2.0/24"
    e = "10.10.3.0/24"
  }

  name           = "${var.prefix}-subnet-${each.key}"
  zone           = "ru-central1-${each.key}"
  network_id     = yandex_vpc_network.main.id
  v4_cidr_blocks = [each.value]
}
