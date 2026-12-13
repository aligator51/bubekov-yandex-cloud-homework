terraform {
  required_version = ">= 1.5.0"
  required_providers {
    yandex = {
      source  = "yandex-cloud/yandex"
      version = "0.194.0"
    }
  }
}

# Authentication is taken from YC_TOKEN, YC_CLOUD_ID, YC_FOLDER_ID.
provider "yandex" {
  zone = "ru-central1-d"
}

locals {
  vm_name = "${var.folder_name}-docker-engine"
  zone    = "ru-central1-d"
}

resource "yandex_vpc_network" "bookstore" {
  name = "${var.folder_name}-network"
}

resource "yandex_vpc_subnet" "bookstore" {
  name           = "${var.folder_name}-subnet"
  zone           = local.zone
  network_id     = yandex_vpc_network.bookstore.id
  v4_cidr_blocks = ["192.168.10.0/24"]
}

resource "yandex_compute_instance" "bookstore" {
  name        = local.vm_name
  hostname    = local.vm_name
  zone        = local.zone
  platform_id = "standard-v3"

  resources {
    cores         = 2
    core_fraction = 20
    memory        = 8
  }

  scheduling_policy {
    preemptible = true
  }

  boot_disk {
    auto_delete = true
    initialize_params {
      name     = "${local.vm_name}-boot-disk"
      type     = "network-ssd"
      size     = 25
      image_id = var.coi_image_id
    }
  }

  network_interface {
    subnet_id = yandex_vpc_subnet.bookstore.id
    nat       = true
  }

  metadata = {
    docker-compose = file("${path.module}/docker-compose.yaml")
    user-data = "#cloud-config\n${yamlencode({
      ssh_pwauth = false
      users = [{
        name                = "yc-user"
        sudo                = "ALL=(ALL) NOPASSWD:ALL"
        shell               = "/bin/bash"
        ssh_authorized_keys = [trimspace(file(pathexpand("~/.ssh/${local.vm_name}.pub")))]
      }]
    })}"
  }
}
