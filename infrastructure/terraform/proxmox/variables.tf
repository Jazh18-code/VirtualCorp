# Variables del projecte Terraform (delegacio 02)
# El secret del token NO va aqui: es posa a terraform.local.tfvars (ignorat per git)
# o amb la variable d'entorn TF_VAR_proxmox_api_token_secret

variable "proxmox_endpoint" {
  description = "URL de l'API de Proxmox (s'hi arriba per la VPN WireGuard)"
  type        = string
  default     = "https://10.2.0.133:8006/"
}

variable "proxmox_node" {
  description = "Nom del node de Proxmox"
  type        = string
  default     = "pve01"
}

variable "proxmox_api_token_id" {
  description = "Identificador del token API (usuari!token)"
  type        = string
  default     = "terraform@pve!tf"
}

variable "proxmox_api_token_secret" {
  description = "Secret del token API"
  type        = string
  sensitive   = true
}

variable "lxc_template" {
  description = "Plantilla LXC Debian 13 descarregada a pve01 amb pveam"
  type        = string
  default     = "local:vztmpl/debian-13-standard_13.6-1_amd64.tar.zst"
}

variable "ssh_public_key_files" {
  description = "Claus publiques autoritzades a root (professor i meva)"
  type        = list(string)
  default = [
    "../../../configs/ssh/vcorp_auditor.pub",
    "../../../configs/ssh/vcorp_sysadmin.pub",
  ]
}

# Contenidor del servei DHCP (Kea). IP fixa perque ha d'arrencar abans que el DHCP
variable "dhcp01" {
  description = "Dades del contenidor dhcp01"
  type = object({
    id        = number
    hostname  = string
    address   = string
    gateway   = string
    dns       = string
    bridge    = string
    cores     = number
    memory    = number
    disk_gb   = number
    datastore = string
  })
  default = {
    id        = 201
    hostname  = "dhcp01"
    address   = "10.2.0.136/26"
    gateway   = "10.2.0.129"
    dns       = "8.8.8.8" # provisional, fins que hi hagi dns01
    bridge    = "vmbr0"   # vmbr0 de pve01 esta a la xarxa interna "privada"
    cores     = 1
    memory    = 512
    disk_gb   = 6
    datastore = "local-lvm"
  }
}

# Contenidor del servei DNS (BIND9). IP per DHCP amb reserva a Kea (10.2.0.137)
variable "dns01" {
  description = "Dades del contenidor dns01"
  type = object({
    id          = number
    hostname    = string
    mac_address = string
    bridge      = string
    cores       = number
    memory      = number
    disk_gb     = number
    datastore   = string
  })
  default = {
    id          = 202
    hostname    = "dns01"
    mac_address = "02:00:00:00:00:89" # 02 = MAC local (no es de cap fabricant), 0x89 = 137
    bridge      = "vmbr0"
    cores       = 1
    memory      = 512
    disk_gb     = 6
    datastore   = "local-lvm"
  }
}
