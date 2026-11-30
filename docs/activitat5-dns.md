# Activitat DNS - BIND9 a dns01

Delegació 02 (10.2.0.0/16) - Jhoan Luis Aduviri Zambrana. Nom de la delegació: `jhoanluisaduvirifp25`.

El DNS central és BIND9 al contenidor `dns01` de Proxmox. És autoritatiu per a les zones de la delegació i reenvia la resta de consultes a 8.8.8.8. Kea dona `10.2.0.137` com a DNS a tots els clients.

```bash
nmcli connection up vcorp02   # la VPN, per arribar a Proxmox i als contenidors
make deploy_dns               # Terraform (dhcp01 + dns01) + Ansible (Kea, relays i BIND)
```

## 1. dns01 amb Terraform

Al mateix projecte que `dhcp01` (`infrastructure/terraform/proxmox`), amb el mateix proveïdor, variables i estat.

| | Valor |
|---|---|
| ID | 202 |
| Hostname | dns01 |
| Plantilla | Debian 13 (`debian-13-standard_13.6-1`) |
| Tipus | sense privilegis, `nesting` (systemd) |
| Recursos | 1 core, 512 MB, 6 GB |
| Xarxa | `vmbr0` (xarxa `privada`), IPv4 per **DHCP** |
| MAC | `02:00:00:00:00:89` (fixa) |
| Arrencada | automàtica |
| Accés | claus `vcorp_auditor` i `vcorp_sysadmin` a root |

**La MAC**: el `02` del principi vol dir que és una MAC *local* (té el bit d'"administrada localment"), així que no és de cap fabricant. El darrer octet `89` en hexadecimal és 8×16 + 9 = **137**, com la IP 10.2.0.137. No coincideix amb cap MAC del laboratori: les de VirtualBox comencen per `08:00:27` i les de Proxmox per `BC:24:11`.

El pla abans d'aplicar: `Plan: 2 to add, 0 to change, 0 to destroy` (dns01 i el fitxer d'inventari). dhcp01 no es toca. El segon pla: *No changes*.

He afegit el proveïdor `hashicorp/local` (`~> 2.9.0`, fixat a 2.9.1 al `.terraform.lock.hcl`).

### Inventari d'Ansible generat per Terraform

Terraform escriu `automation/ansible/inventories/proxmox_lxc.yml` amb `yamlencode` i el recurs `local_file` (depèn dels dos contenidors). No s'edita a mà i és al `.gitignore`.

```yaml
all:
  children:
    proxmox_lxc:
      children:
        terraform_services:
          hosts:
            dhcp01:
              hostname: dhcp01
              vcorp_mac_address: bc:24:11:4a:f8:a9   # del recurs (network_interface[0].mac_address)
              vcorp_network: privada
              vcorp_ipv4_cidr: 10.2.0.136/26          # nomes perque Terraform li posa IP fixa
              ansible_host: 10.2.0.136
              vcorp_vmid: 201
            dns01:
              hostname: dns01
              vcorp_mac_address: 02:00:00:00:00:89
              vcorp_network: privada                  # sense IP: va per DHCP
              vcorp_vmid: 202
        kea_dhcp:
          hosts: { dhcp01: {} }
        bind_dns:
          hosts: { dns01: {} }
```

`ansible.cfg` ara carrega la carpeta `inventories/` (`lab.yml` + `proxmox_lxc.yml`). `dhcp01` ja no és a `lab.yml`.

La IP de dns01 és a `group_vars/all/serveis.yml`:

```yaml
terraform_service_ip_assignments:
  - hostname: dns01
    ip_address: 10.2.0.137
```

`group_vars/terraform_services.yml` treu d'aquesta llista l'`ansible_host` dels serveis que no tenen IP fixa.

## 2. Canvis al rol kea_dhcp

- Afegeix una reserva per a cada host del grup `terraform_services`: MAC i xarxa de l'inventari; IP de `vcorp_ipv4_cidr` si n'hi ha i, si no, de `terraform_service_ip_assignments`. Ara hi ha reserva per a `dhcp01` (.136) i `dns01` (.137).
- Abans comprova que cada servei té MAC, una xarxa que existeix, una sola IP, i que la IP és dins la subxarxa i fora del pool (`ansible.utils`).
- Les reserves de VirtualBox continuen sortint de `configs/address-plan.tsv`. Allà `dhcp01` i `dns01` tenen ara el tipus `terraform`.
- El domini que dona Kea ara és `jhoanluisaduvirifp25.lan`.
- **Correcció**: s'han afegit els reintents dels sockets (veure problemes).

## 3. Rol bind_dns

```
roles/bind_dns/
├── defaults/main.yml          # ACL, reenviador, valors del SOA
├── tasks/main.yml
├── handlers/main.yml          # named-checkconf -z i rndc reload
└── templates/
    ├── named.conf.options.j2  # opcions globals
    ├── named.conf.local.j2    # declaracio de les zones
    └── zona.db.j2             # dades d'una zona
inventories/group_vars/bind_dns/zones.yml   # quins noms hi ha a cada zona
```

Tasques:

1. Si BIND encara no funciona, posa `8.8.8.8` a `/etc/resolv.conf` de forma temporal. El DHCP dona com a DNS el mateix dns01 i, sense BIND, no es podria fer `apt`. Al final es treu.
2. Instal·la `bind9` i `bind9-dnsutils`.
3. Llegeix el pla d'adreçament i fa un diccionari nom → IP. Comprova que tots els equips de les zones hi són.
4. Escriu els fitxers de zona (`/etc/bind/zones/db.<zona>`, `root:bind 640`), validats amb `named-checkzone` abans de copiar-los.
5. Escriu `named.conf.options` i `named.conf.local`, validats amb `named-checkconf`.
6. Si algun fitxer canvia, el handler fa `named-checkconf -z` (tota la configuració amb les zones) i, si és correcte, `rndc reload`. Si hi ha un error, BIND continua amb la configuració anterior.
7. Servei `named` actiu i activat a l'arrencada.

Si no canvia res, no es toca cap fitxer ni es recarrega BIND (segona execució: `changed=0`).

## 4. Zones

Les IPs surten de `configs/address-plan.tsv`, el mateix fitxer que fa servir Kea per a les reserves. Si canvio una reserva, el DNS canvia sol.

| Zona | Registres |
|---|---|
| `jhoanluisaduvirifp25.com` (DMZ) | `websrv` 10.2.0.197, `www` → CNAME websrv |
| `jhoanluisaduvirifp25.lan` (interna) | `pve01` .133, `dhcp01` .136, `dns01` .137, `dbsrv` .134, `infosrv` .135, `websrv` .197 |
| `planta00.jhoanluisaduvirifp25.lan` | `printer` 10.2.0.65, `expo1-4` .33-.36, `gw` 10.2.0.1 |
| `planta01.jhoanluisaduvirifp25.lan` | `printer` 10.2.1.65, `gw` 10.2.1.1 |
| `planta02.jhoanluisaduvirifp25.lan` | `printer` 10.2.2.65, `gw` 10.2.2.1 |
| `planta03.jhoanluisaduvirifp25.lan` | `printer` 10.2.3.65, `gw` 10.2.3.1, `gw-direccio` 10.2.3.129 |

- Totes les zones tenen `ns1` → 10.2.0.137 i el NS apunta a `ns1`.
- A la zona `.lan` hi ha la delegació de cada subzona (`NS` + `A` de `ns1.plantaXX`). El mateix servidor serveix les subzones.
- **Direcció** és part de la planta 3: la seva impressora és `printer.planta03` i el seu router `gw-direccio.planta03.jhoanluisaduvirifp25.lan`. Els PCs de direcció van per DHCP dinàmic, així que no tenen registre fix.

SOA:

| Camp | Valor | Per què |
|---|---|---|
| serial | 2026120101 (AAAAMMDDnn) | s'ha d'augmentar (variable `bind_serial`) quan canvien registres |
| refresh / retry | 3600 / 900 | valors normals, però no hi ha cap secundari |
| expire | 1209600 (2 setmanes) | |
| TTL negatiu | 300 | si es crea un nom nou, els clients no el tenen "no existeix" gaire estona |
| TTL | 3600 | les IPs són reserves, canvien poc |

## 5. Seguretat

| Mesura | Configuració |
|---|---|
| Qui pot preguntar | `acl vcorp`: les 7 LAN (10.2.0.0/25, 10.2.0.128/26, 10.2.0.192/27, 10.2.1.0/24, 10.2.2.0/24, 10.2.3.0/24), la VPN (10.2.10.0/24) i 127.0.0.1. `allow-query { vcorp; }` |
| Recursió | `allow-recursion { vcorp; }` i `allow-query-cache { vcorp; }`. No és un resolvedor obert |
| Domini extern | `forwarders { 8.8.8.8; }` amb `forward only` |
| Transferències de zona | `allow-transfer { none; }` (no hi ha DNS secundari) |
| Versió | `version "no disponible"` |
| Ports | UDP i TCP 53 |
| Fitxers | `root:bind 640` |
| Logs | `journalctl -u named` (les consultes rebutjades surten com a `denied`) |

Els enllaços entre routers (10.2.0.224/28) no són a l'ACL: no tenen clients.

**Funció autoritativa i recursiva al mateix servidor**: dns01 és un DNS intern. No es pot arribar a ell des d'Internet (està darrere del NAT de mikrotik0) i les ACL limiten la recursió a VirtualCorp. Si la zona `.com` s'hagués de publicar a Internet, caldria un servidor autoritatiu a la DMZ, sense recursió, separat d'aquest.

**Tallafoc**: no hi ha cap regla nova. El trànsit de les LAN cap a la xarxa privada no està filtrat als routers i l'accés el controlen les ACL de BIND. Des d'Internet no s'hi pot arribar.

## 6. Proves

Evidències a `docs/evidencies/`: `terraform-plan-dns.txt`, `terraform-apply-dns.txt`, `terraform-plan-dns-2.txt`, `ansible-dns.txt`, `dns-proves.txt` (`automation/scripts/validate_dns.sh`) i `dns-proves-servidor.txt`.

| Prova | Resultat |
|---|---|
| Inventari | `ansible-inventory --graph`: dns01 a `bind_dns` i `terraform_services` |
| Reserva de dns01 | Kea dona 10.2.0.137 a 02:00:00:00:00:89, també després de reiniciar dns01 |
| BIND | 9.20.30, actiu i activat, escolta UDP i TCP 53, `named-checkconf -z` carrega les 6 zones |
| Zones (dig des del meu PC per la VPN) | SOA, NS i A correctes a les 6 zones, amb el flag `aa` (resposta autoritativa) |
| example.com | resolt, sense `aa`. A la captura es veu dns01 preguntant a 8.8.8.8 |
| AXFR | `Transfer failed` |
| Des de mikrotik1 (10.2.0.226, fora de l'ACL) | les consultes fallen; al log de BIND surt `query ... denied` |
| Un client per segment (websrv, dbsrv, conserge1, pc-pl1, pc-pl2, pc-pl3, pc-direccio) | tots reben `nameserver 10.2.0.137` i `domain jhoanluisaduvirifp25.lan` per DHCP, i resolen dbsrv.lan, la impressora de la seva planta, websrv.com i example.com |
| Reinici de dns01 | BIND torna a arrencar sol i les consultes funcionen |
| Reinici de dhcp01 | Kea torna a obrir el socket (amb la correcció) |
| Segona execució del playbook | `changed=0` als 7 equips |
| Segon `terraform plan` | No changes |

## 7. Problemes

| Problema | Causa | Solució |
|---|---|---|
| dns01 no rebia IP, encara que les peticions arribaven a dhcp01 (ho vaig veure amb `tcpdump`) | Kea arrencava abans que `eth0` estigués UP (`DHCPSRV_OPEN_SOCKET_FAIL ... eth0 is down`) i, per defecte, no ho torna a provar: després de reiniciar dhcp01 el DHCP no funcionava | `service-sockets-max-retries: 60`, `service-sockets-retry-wait-time: 5000` i `service-sockets-require-all: true` a la configuració de Kea. Provat reiniciant dhcp01 |
| `Conditionals must have a boolean result` | Ansible 2.20 és estricte i el filtre `ipaddr` torna un text | Comprovació amb un filtre que torna booleà |
| El test `ansible.utils.in_network` donava `false` per a una IP que sí és de la xarxa | Comportament d'aquesta versió de la col·lecció | Filtre `ansible.utils.network_in_usable`, que torna `true` correctament |
| `object of type 'dict' has no attribute 'equip'` a la plantilla de zona | `default(...)` s'avalua sempre, encara que el registre tingui `ip` | `{{ r.ip if r.ip is defined else bind_ips[r.equip] }}` |
| No es podia instal·lar BIND | El DNS de dns01 (per DHCP) és ell mateix, i encara no hi ha BIND | DNS temporal 8.8.8.8 només fins que BIND funciona |
| dns01 tenia una IP del pool | Es va crear abans que hi hagués la reserva | El playbook mira si dns01 respon a .137 i, si no, el reinicia (`pct reboot`) perquè la demani de nou |
