# Terraform - contenidors LXC a Proxmox (delegació 02)

Crea els contenidors `dhcp01` (Kea) i `dns01` (BIND9) a `pve01` i escriu l'inventari d'Ansible `automation/ansible/inventories/proxmox_lxc.yml`. Després Ansible hi instal·la els serveis (playbook `configure_dhcp_dns.yml`). Tot junt: `make deploy_dns` (o `make deploy_dhcp` només per a Kea i els relays).

`dns01` i l'inventari generat s'expliquen a [docs/activitat5-dns.md](../../../docs/activitat5-dns.md).

- Terraform **v1.17.2** (cal 1.6 o més), instal·lat al meu PC des del repositori APT de HashiCorp.
- Proveïdors **bpg/proxmox 0.112.0** (`~> 0.112.0`) i **hashicorp/local 2.9.1** (`~> 2.9.0`), fixats a `.terraform.lock.hcl`.
- S'arriba a l'API de Proxmox (`https://10.2.0.133:8006/`) per la VPN WireGuard: `nmcli connection up vcorp02`.

## Fitxers

| Fitxer | Què hi ha | A git? |
|---|---|---|
| `main.tf` | proveïdors, contenidors `dhcp01` i `dns01`, i `local_file` de l'inventari | sí |
| `variables.tf` | endpoint, node, id del token, plantilla, claus ssh i dades de `dhcp01` | sí |
| `.terraform.lock.hcl` | versió i sumes del proveïdor | sí |
| `terraform.local.tfvars` | **secret del token** (permisos 600) | **no** (`*.tfvars`) |
| `.terraform/` | proveïdor descarregat | no |
| `terraform.tfstate` | estat | no (`*.tfstate`) |
| `tfplan` | pla desat | no |

## Preparació de Proxmox (una sola vegada)

Usuari de servei i token només per a Terraform, amb un rol que només té el que cal per als contenidors (des de pve01, com a root):

```bash
pveum role add TerraformLXC -privs "Sys.Audit,Datastore.Audit,Datastore.AllocateSpace,Datastore.AllocateTemplate,VM.Allocate,VM.Audit,VM.Config.CPU,VM.Config.Memory,VM.Config.Disk,VM.Config.Network,VM.Config.Options,VM.PowerMgmt,SDN.Use"
pveum user add terraform@pve --comment "Terraform"
pveum aclmod / -user terraform@pve -role TerraformLXC
pveum user token add terraform@pve tf --privsep 1
pveum aclmod / -token 'terraform@pve!tf' -role TerraformLXC
```

El secret que surt només es mostra una vegada. El poso a `terraform.local.tfvars`:

```hcl
proxmox_api_token_secret = "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx"
```

```bash
chmod 600 terraform.local.tfvars
```

(També es pot fer amb la variable d'entorn `TF_VAR_proxmox_api_token_secret`.)

Plantilla Debian 13 (l'emmagatzematge `local` té el contingut `vztmpl`):

```bash
pveam update
pveam available --section system | grep debian-13
pveam download local debian-13-standard_13.6-1_amd64.tar.zst
```

## Ús

```bash
cd infrastructure/terraform/proxmox
terraform init
terraform fmt -recursive
terraform validate
terraform plan -var-file=terraform.local.tfvars
terraform apply -var-file=terraform.local.tfvars
```

Llegeixo el pla abans d'aplicar. `make deploy_dhcp` fa `plan -out=tfplan` i aplica aquest pla exacte.

## dhcp01

| | Valor |
|---|---|
| ID | 201 |
| Hostname | dhcp01 |
| Plantilla | `local:vztmpl/debian-13-standard_13.6-1_amd64.tar.zst` |
| Tipus | sense privilegis (`unprivileged = true`) |
| `features` | només `nesting = true` (el systemd de Debian 13 el necessita en un contenidor sense privilegis). Cap altra funció privilegiada |
| CPU / RAM / disc | 1 core / 512 MB / 6 GB a `local-lvm` |
| Xarxa | `eth0` al bridge `vmbr0` de pve01 (xarxa interna `privada`) |
| IP | 10.2.0.136/26, gateway 10.2.0.129 (fixa: ha d'arrencar abans del DHCP) |
| DNS | 8.8.8.8 (provisional, fins que hi hagi dns01) |
| Arrencada | `start_on_boot = true` |
| Accés | claus `vcorp_auditor` i `vcorp_sysadmin` a root |

## Verificació

- `pct list` a pve01: `201 running dhcp01`.
- `ssh -i ~/.ssh/vcorp_sysadmin root@10.2.0.136` funciona.
- Segon `terraform plan`: *No changes. Your infrastructure matches the configuration.* (`docs/evidencies/terraform-plan-2.txt`)

## Problema: el contenidor no tenia xarxa fora de pve01

dhcp01 arribava a pve01 però no a mikrotik0. Amb `tcpdump` vaig veure que les preguntes ARP sortien i mikrotik0 contestava, però la resposta no arribava a pve01. pve01 és una VM de VirtualBox i el contenidor té una MAC pròpia: VirtualBox, per defecte, no entrega a una VM les trames que van a una MAC que no és la seva.

Solució: `--nic-promisc1 allow-all` a pve01 (ara és a `deploy_pve.sh`). VirtualBox només ho aplica quan s'engega la targeta, així que vaig haver de reiniciar pve01.
