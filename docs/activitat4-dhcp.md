# Activitat 4 - DHCP centralitzat amb Kea, Terraform i relays

Delegació 02 (10.2.0.0/16) - Jhoan Luis Aduviri Zambrana

Un sol servidor DHCP (Kea) al contenidor `dhcp01` de Proxmox dona adreça a totes les LAN. Els routers fan de DHCP relay i li passen les peticions de cada xarxa.

- `dhcp01` el crea **Terraform**: [infrastructure/terraform/proxmox/README.md](../infrastructure/terraform/proxmox/README.md)
- Kea i els relays els configura **Ansible**: rols `kea_dhcp` i `dhcp_relay`, playbook `automation/ansible/playbooks/configure_dhcp_dns.yml`
- Tot junt: `make deploy_dhcp` (amb la VPN activada: `nmcli connection up vcorp02`)

## 1. Adreces fixes, reserves i pools

Font única: [configs/address-plan.tsv](../configs/address-plan.tsv). Columnes: `nom`, `xarxa`, `ip`, `mac` (la de VirtualBox, `macaddress1` de `VBoxManage showvminfo`) i `tipus`:

| tipus | Què vol dir | Equips |
|---|---|---|
| `fixa` | IP posada a mà, perquè arrenquen abans que el DHCP. Kea no els toca | pve01 .133, dhcp01 .136, dns01 .137 (futur) |
| `reserva` | Kea dona sempre la mateixa IP a aquesta MAC | dbsrv .134, infosrv .135, websrv .197, printer0-3 .65, expo1-4 .33-.36 |
| `dinamica` | IP del pool de la seva LAN | conserge1-2, pc-pl1, pc-pl2, pc-pl3, pc-direccio |

El rol `kea_dhcp` llegeix aquest fitxer (`community.general.read_csv`) i posa a Kea les files de tipus `reserva`. Així les adreces només s'escriuen en un lloc.

Subxarxes de Kea (`automation/ansible/inventories/group_vars/dhcp/kea.yml`):

| id | Xarxa | Subxarxa | Gateway | Pool dinàmic | Reserves (fora del pool) |
|---|---|---|---|---|---|
| 1 | dmz | 10.2.0.192/27 | 10.2.0.193 | .210 - .222 | websrv .197 |
| 2 | privada | 10.2.0.128/26 | 10.2.0.129 | .160 - .190 | dbsrv .134, infosrv .135 |
| 3 | pl0 | 10.2.0.0/25 | 10.2.0.1 | .100 - .126 | expo1-4 .33-.36, printer0 .65 |
| 4 | pl1 | 10.2.1.0/24 | 10.2.1.1 | .100 - .250 | printer1 .65 |
| 5 | pl2 | 10.2.2.0/24 | 10.2.2.1 | .100 - .250 | printer2 .65 |
| 6 | pl3 | 10.2.3.0/25 | 10.2.3.1 | .100 - .126 | printer3 .65 |
| 7 | pl3_direccio | 10.2.3.128/25 | 10.2.3.129 | .140 - .254 | - |

Opcions per a tots: DNS `10.2.0.137` (dns01, propera activitat) i domini `virtualcorp.local`. Lease d'1 hora.

No hi ha subxarxa per als enllaços entre routers (10.2.0.224/28) ni per al túnel VPN (10.2.10.0/24): no tenen clients.

## 2. Kea (rol `kea_dhcp`)

1. Instal·la `kea-dhcp4-server` (Debian 13: Kea 2.6.3).
2. Llegeix el pla d'adreçament i es queda amb les reserves.
3. Fa `/etc/kea/kea-dhcp4.conf` amb la plantilla `kea-dhcp4.conf.j2`. El mòdul `template` té `validate: kea-dhcp4 -t %s`: si el fitxer té un error no es copia i Kea continua amb l'anterior.
4. Si el fitxer ha canviat, el handler reinicia Kea. Si no, no el toca.
5. Servei activat a l'arrencada i comprovació que està `active`.

Kea escolta a `eth0` de dhcp01. Les peticions dels relays arriben com a unicast i Kea tria la subxarxa per l'adreça del relay (`giaddr`).

## 3. Relays (rol `dhcp_relay`)

Llista de relays de cada router a `inventories/host_vars/mikrotikN.yml`. El servidor (`dhcp_relay_server: 10.2.0.136`) és a `group_vars/routeros`.

| Router | Relay | Interfície | local-address |
|---|---|---|---|
| mikrotik0 | vcorp-dmz | ether3 | 10.2.0.193 |
| mikrotik0 | vcorp-privada | ether4 | 10.2.0.129 |
| mikrotik1 | vcorp-planta00 | ether4 | 10.2.0.1 |
| mikrotik2 | vcorp-planta01 | ether4 | 10.2.1.1 |
| mikrotik2 | vcorp-planta02 | ether5 | 10.2.2.1 |
| mikrotik3 | vcorp-planta03 | ether3 | 10.2.3.1 |
| mikrotik3 | vcorp-direccio | ether4 | 10.2.3.129 |

Cap relay als enllaços entre routers ni a `wg-vcorp`.

Per a cada relay el rol: mira si existeix (`print count-only`). Si no, el crea. Si existeix, llegeix `interfície,servidor,local-address,disabled` i, si no és exactament el que toca (o està desactivat), el corregeix amb `set ... disabled=no`. Si ja està bé, no fa res.

Les respostes de Kea tornen als routers gràcies a les rutes de RIP (dhcp01 té de gateway mikrotik0).

A l'inventari, `mikrotik0` va pel port 2200 de VirtualBox i `mikrotik1-3` per les seves IPs d'enllaç (10.2.0.226, .230, .234) a través de la VPN.

## 4. Proves

Evidències a `docs/evidencies/`: `terraform-plan-1.txt`, `terraform-apply.txt`, `terraform-plan-2.txt`, `ansible-dhcp.txt`, `dhcp-proves.txt`. Els clients es proven d'un en un amb `automation/scripts/validate_dhcp.sh`.

| Prova | Resultat |
|---|---|
| Segon `terraform plan` | No changes |
| Playbook 1a vegada | Kea instal·lat i configurat, 7 relays creats |
| Playbook 2a vegada | `changed=0` als 5 equips |
| Relay espatllat a mà (`disabled=yes`, `local-address=10.2.1.99`) | el playbook el detecta i el deixa bé (`changed=1`) |
| Kea | actiu, activat a l'arrencada, escolta a eth0, 7 subxarxes, 0 errors al log |
| `/ip dhcp-relay print detail` | els 7 actius, `dhcp-server=10.2.0.136`, interfície i local-address correctes |

Un client per LAN:

| Client | LAN | IP rebuda | Màscara | Gateway | DNS |
|---|---|---|---|---|---|
| websrv | dmz | 10.2.0.197 (reserva) | /27 | 10.2.0.193 | 10.2.0.137 |
| dbsrv | privada | 10.2.0.134 (reserva) | /26 | 10.2.0.129 | 10.2.0.137 |
| expo1 | pl0 | 10.2.0.33 (reserva) | /25 | 10.2.0.1 | 10.2.0.137 |
| conserge1 | pl0 | 10.2.0.100 (pool) | /25 | 10.2.0.1 | 10.2.0.137 |
| pc-pl1 | pl1 | 10.2.1.100 (pool) | /24 | 10.2.1.1 | 10.2.0.137 |
| pc-pl2 | pl2 | 10.2.2.100 (pool) | /24 | 10.2.2.1 | 10.2.0.137 |
| pc-pl3 | pl3 | 10.2.3.100 (pool) | /25 | 10.2.3.1 | 10.2.0.137 |
| pc-direccio | pl3_direccio | 10.2.3.140 (pool) | /25 | 10.2.3.129 | 10.2.0.137 |

Reserva de `printer1` (MAC 08:00:27:46:8e:31): rep 10.2.1.65 a la primera arrencada, després de deixar i tornar a demanar el lease (`ifdown`/`ifup`) i després de reiniciar.

El DNS 10.2.0.137 encara no respon (dns01 es fa a la propera activitat).

Per entrar als clients de les plantes (que no són a la VPN) salto per dhcp01: `ssh -F configs/ssh/ssh_config 10.2.1.100`.

## 5. Problemes

| Problema | Causa | Solució |
|---|---|---|
| dhcp01 no arribava a mikrotik0 (només a pve01) | VirtualBox no entrega a pve01 les trames per a la MAC del contenidor | `--nic-promisc1 allow-all` a pve01 i reiniciar-lo (detall al README de Terraform) |
| La plantilla Debian 13 trigava molt a baixar | pve01 surt a internet pel NAT de VirtualBox | Esperar; `deploy_dhcp.sh` només la baixa si no hi és |
| `make deploy_dhcp` fallava amb error 255 en connectar a pve01 | La clau ssh de pve01 no era a `known_hosts` | El script fa servir l'entrada `pve01` de `configs/ssh/ssh_config`. A més, després del `terraform apply` actualitza la clau de dhcp01 a `known_hosts` (si es torna a crear en té una de nova) |
| `read_csv` i els comentaris | `read_csv` no accepta línies de comentari | El TSV només té la capçalera i les dades; l'explicació és aquí |
