# Terraform: contenidors LXC a Proxmox (delegacio 02)

terraform {
  required_version = ">= 1.6"

  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "~> 0.112.0"
    }
  }
}

provider "proxmox" {
  endpoint  = var.proxmox_endpoint
  api_token = "${var.proxmox_api_token_id}=${var.proxmox_api_token_secret}"
  # pve01 te el certificat autofirmat que crea Proxmox (laboratori)
  insecure = true
}

# Contenidor dhcp01: Debian 13 sense privilegis amb Kea DHCP
resource "proxmox_virtual_environment_container" "dhcp01" {
  node_name     = var.proxmox_node
  vm_id         = var.dhcp01.id
  description   = "Kea DHCP de la delegacio 02. Gestionat per Terraform"
  tags          = ["vcorp", "dhcp"]
  unprivileged  = true
  start_on_boot = true
  started       = true

  # nesting: el systemd de Debian 13 el necessita dins d'un contenidor sense privilegis
  features {
    nesting = true
  }

  cpu {
    cores = var.dhcp01.cores
  }

  memory {
    dedicated = var.dhcp01.memory
  }

  disk {
    datastore_id = var.dhcp01.datastore
    size         = var.dhcp01.disk_gb
  }

  operating_system {
    template_file_id = var.lxc_template
    type             = "debian"
  }

  network_interface {
    name   = "eth0"
    bridge = var.dhcp01.bridge
  }

  initialization {
    hostname = var.dhcp01.hostname

    ip_config {
      ipv4 {
        address = var.dhcp01.address
        gateway = var.dhcp01.gateway
      }
    }

    dns {
      servers = [var.dhcp01.dns]
    }

    # claus ssh de root: professor i meva
    user_account {
      keys = [for f in var.ssh_public_key_files : trimspace(file(f))]
    }
  }
}

output "dhcp01" {
  description = "Contenidor dhcp01"
  value = {
    id      = proxmox_virtual_environment_container.dhcp01.vm_id
    address = var.dhcp01.address
  }
}
