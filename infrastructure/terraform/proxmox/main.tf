# Terraform: contenidors LXC a Proxmox (delegacio 02)

terraform {
  required_version = ">= 1.6"

  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "~> 0.112.0"
    }
    # per escriure l'inventari d'Ansible
    local = {
      source  = "hashicorp/local"
      version = "~> 2.9.0"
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

# Contenidor dns01: Debian 13 sense privilegis amb BIND9
# IP per DHCP: Kea li dona 10.2.0.137 amb una reserva per a la seva MAC fixa
resource "proxmox_virtual_environment_container" "dns01" {
  node_name     = var.proxmox_node
  vm_id         = var.dns01.id
  description   = "BIND9 DNS de la delegacio 02. Gestionat per Terraform"
  tags          = ["vcorp", "dns"]
  unprivileged  = true
  start_on_boot = true
  started       = true

  features {
    nesting = true
  }

  cpu {
    cores = var.dns01.cores
  }

  memory {
    dedicated = var.dns01.memory
  }

  disk {
    datastore_id = var.dns01.datastore
    size         = var.dns01.disk_gb
  }

  operating_system {
    template_file_id = var.lxc_template
    type             = "debian"
  }

  # MAC local i fixa (02:...) perque la reserva de Kea no canvii mai. 0x89 = 137
  network_interface {
    name        = "eth0"
    bridge      = var.dns01.bridge
    mac_address = var.dns01.mac_address
  }

  initialization {
    hostname = var.dns01.hostname

    ip_config {
      ipv4 {
        address = "dhcp"
      }
    }

    user_account {
      keys = [for f in var.ssh_public_key_files : trimspace(file(f))]
    }
  }
}

# Inventari d'Ansible amb els serveis que gestiona Terraform.
# La MAC surt del recurs; la IP nomes si Terraform la posa fixa (dns01 va per DHCP)
locals {
  serveis = {
    dhcp01 = {
      hostname          = proxmox_virtual_environment_container.dhcp01.initialization[0].hostname
      vcorp_vmid        = proxmox_virtual_environment_container.dhcp01.vm_id
      vcorp_mac_address = lower(proxmox_virtual_environment_container.dhcp01.network_interface[0].mac_address)
      vcorp_network     = "privada"
      vcorp_ipv4_cidr   = var.dhcp01.address
      ansible_host      = split("/", var.dhcp01.address)[0]
    }
    dns01 = {
      hostname          = proxmox_virtual_environment_container.dns01.initialization[0].hostname
      vcorp_vmid        = proxmox_virtual_environment_container.dns01.vm_id
      vcorp_mac_address = lower(proxmox_virtual_environment_container.dns01.network_interface[0].mac_address)
      vcorp_network     = "privada"
      # sense IP: Kea l'assigna amb una reserva (terraform_service_ip_assignments a Ansible)
    }
  }

  ansible_inventory = {
    all = {
      children = {
        proxmox_lxc = {
          children = {
            terraform_services = {
              hosts = local.serveis
            }
            kea_dhcp = {
              hosts = { dhcp01 = {} }
            }
            bind_dns = {
              hosts = { dns01 = {} }
            }
          }
        }
      }
    }
  }
}

resource "local_file" "ansible_inventory" {
  filename        = "${path.module}/../../../automation/ansible/inventories/proxmox_lxc.yml"
  content         = "# Fitxer generat per Terraform (infrastructure/terraform/proxmox). NO editar a ma\n${yamlencode(local.ansible_inventory)}"
  file_permission = "0644"

  depends_on = [
    proxmox_virtual_environment_container.dhcp01,
    proxmox_virtual_environment_container.dns01,
  ]
}

output "dhcp01" {
  description = "Contenidor dhcp01"
  value = {
    id      = proxmox_virtual_environment_container.dhcp01.vm_id
    address = var.dhcp01.address
  }
}

output "dns01" {
  description = "Contenidor dns01"
  value = {
    id          = proxmox_virtual_environment_container.dns01.vm_id
    mac_address = proxmox_virtual_environment_container.dns01.network_interface[0].mac_address
  }
}
