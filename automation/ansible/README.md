# Activitat 3 - Ansible i VPN WireGuard

Delegació 02 (10.2.0.0/16) - Jhoan Luis Aduviri Zambrana

Amb Ansible engego i aturo els quatre routers i configuro una VPN WireGuard a `mikrotik0` per poder entrar de forma xifrada a les xarxes d'administració de VirtualCorp.

El node de control és el meu PC (Ubuntu): Ansible core 2.20, amb les col·leccions `community.routeros` 3.14 i `ansible.netcommon` 8.2 (ja venen amb el paquet `ansible` d'Ubuntu), `paramiko` per a `network_cli` i `wireguard-tools`.

```bash
sudo apt install ansible wireguard-tools python3-paramiko
ansible-galaxy collection list | grep -E 'routeros|netcommon'
```

## Estructura

```
automation/ansible/
├── ansible.cfg
├── inventories/
│   ├── lab.yml                      # localhost (VirtualBox) i mikrotik0 (RouterOS)
│   └── group_vars/all/wireguard.yml # variables de la VPN (sense secrets)
├── playbooks/
│   ├── start_routers.yml
│   ├── stop_routers.yml
│   └── configure_wireguard.yml
└── roles/
    ├── start_vm/          # engegar una VM si no ho està
    ├── stop_vm/           # aturada ordenada (ACPI) i esperar poweroff
    ├── vbox_udp_forward/  # reenviament UDP de VirtualBox cap a mikrotik0
    ├── wireguard_client/  # claus del client i fitxer .conf (al meu PC)
    └── wireguard_server/  # interficie, peer i tallafoc a mikrotik0
```

Tot s'executa des de `automation/ansible`.

## 1. Engegar i aturar els routers

```bash
ansible-inventory --list
ansible-playbook playbooks/start_routers.yml
ansible-playbook playbooks/stop_routers.yml
```

Els rols `start_vm` i `stop_vm` miren primer l'estat de la VM amb `VBoxManage showvminfo --machinereadable` i només actuen si cal, així que es poden executar tantes vegades com vulgui (idempotència). L'aturada és amb el botó ACPI i el rol espera fins que la VM queda en `poweroff`.

Proves (`docs/evidencies/ansible-start-stop.txt`):

| Execució | Resultat |
|---|---|
| start 1a vegada | `changed=4` (engega els 4 routers) |
| start 2a vegada | `changed=0`, `skipped=4` (no torna a engegar res) |
| stop 1a vegada | `changed=4`, i `VBoxManage list runningvms` surt buit |
| stop 2a vegada | `changed=0`, `skipped=8` (no envia cap ordre) |

Els missatges `FAILED - RETRYING` de l'aturada no són errors: és l'`until` del rol esperant que el router s'acabi d'apagar.

## 2. VPN WireGuard

```bash
ansible-playbook playbooks/configure_wireguard.yml
nmcli connection import type wireguard file ../../artifacts/vpn/vcorp02.conf
```

### Adreçament i variables

Totes les variables no secretes són a `inventories/group_vars/all/wireguard.yml`:

| Variable | Valor | |
|---|---|---|
| `wg_tunnel_network` | 10.2.10.0/24 | xarxa del túnel (10.xx.10.0/24), no es solapa amb cap xarxa de la delegació |
| `wg_server_address` | 10.2.10.1/24 | mikrotik0 |
| `wg_client_address` | 10.2.10.2/32 | client1 (el meu PC) |
| `wg_interface` | wg-vcorp | interfície WireGuard a mikrotik0 |
| `wg_port` | 51820/udp | port d'escolta |
| `wg_endpoint_host` | 127.0.0.1 | on escolta el reenviament de VirtualBox |
| `wg_allowed_networks` | 10.2.0.128/26, 10.2.0.192/27, 10.2.0.224/28 | xarxes autoritzades |

### Xarxes autoritzades (`AllowedIPs`)

És un accés d'administració, així que només deixo arribar als servidors i als routers:

| Xarxa | Què hi ha |
|---|---|
| 10.2.10.0/24 | el túnel (mikrotik0 és 10.2.10.1) |
| 10.2.0.128/26 | zona privada / CPD (pve01, dbsrv, infosrv) |
| 10.2.0.192/27 | DMZ (websrv) |
| 10.2.0.224/28 | enllaços entre routers (per administrar mikrotik1, 2 i 3) |

Les plantes (pl0-pl3) i direcció **no** hi són. És un túnel dividit: la resta de trànsit, Internet inclòs, surt directament per la connexió del PC.

### Ordre del playbook

1. `start_routers.yml` (importat): engega els routers si cal.
2. `wireguard_client`: genera la clau privada del client amb `wg genkey` (només si no existeix) i en treu la pública amb `wg pubkey`.
3. `vbox_udp_forward`: crea el reenviament UDP de VirtualBox si no hi és.
4. `wireguard_server` a mikrotik0 (per `network_cli`): interfície, adreça, peer i tallafoc. RouterOS genera la clau privada del servidor; jo només llegeixo la pública.
5. `wireguard_client` (`fitxer.yml`): escriu el fitxer del client amb la clau pública de mikrotik0.

A cada objecte de RouterOS primer faig un `print count-only` i només el creo si dona 0. Així la segona execució no duplica res.

### Claus i fitxer del client

- Es guarden a `artifacts/vpn/` (directori 700, fitxers 600). `artifacts/` està al `.gitignore`.
- `client1.key`: clau privada del client. `vcorp02.conf`: fitxer per importar al client.
- Les tasques que llegeixen o escriuen claus privades tenen `no_log: true`.
- La clau SSH de `sysadmin` no és a l'inventari: només el camí (`~/.ssh/vcorp_sysadmin`).

Fitxer del client (la clau privada no es mostra mai):

```
[Interface]
PrivateKey = <clau privada del client>
Address = 10.2.10.2/32

[Peer]
PublicKey = <clau publica de mikrotik0>
Endpoint = 127.0.0.1:51820
AllowedIPs = 10.2.10.0/24, 10.2.0.128/26, 10.2.0.192/27, 10.2.0.224/28
PersistentKeepalive = 25
```

### Reenviament UDP

mikrotik0 només té la targeta NAT de VirtualBox cap a fora, així que VirtualBox ha de passar el port:

```
VBoxManage controlvm mikrotik0 natpf1 "wireguard,udp,127.0.0.1,51820,,51820"
```

Escolta a `127.0.0.1` perquè el client és el mateix PC: ningú de la meva xarxa (wifi, aula) pot connectar-s'hi. Per a un client d'un altre ordinador caldria posar l'adreça del PC, obrir el port al tallafoc d'Ubuntu i, si cal, al router de casa o de l'aula (s'hauria de parlar amb el professor).

### Regles de tallafoc a mikrotik0

| # | Cadena | Regla | Comentari |
|---|---|---|---|
| 0 | input | accept udp 51820 per ether1 | `vcorp-vpn-input`. Va la primera, abans de qualsevol drop |
| 1 | input | drop udp 53 per ether1 | ja hi era (activitat 1) |
| 2 | forward | accept established,related | `vcorp-vpn-established` (les respostes) |
| 3 | forward | accept des de 10.2.10.0/24 cap a la llista `vpn_autoritzades` | `vcorp-vpn-permetre` |
| 4 | forward | drop des de 10.2.10.0/24 | `vcorp-vpn-denegar` (plantes i direcció) |

Per posar la regla d'entrada la primera faig servir `place-before=[:pick [/ip firewall filter find chain=input] 0]`.

### Encaminament (sense NAT)

No hi ha NAT entre el túnel i les xarxes internes. mikrotik0 té la xarxa 10.2.10.0/24 connectada (interfície `wg-vcorp`) i el RIP la reparteix (`redistribute=connected`, de l'activitat 1). Així mikrotik1, 2 i 3 saben tornar els paquets al túnel:

```
mikrotik1: DAr 10.2.10.0/24  10.2.0.225%ether2  main  120
mikrotik2: DAr 10.2.10.0/24  10.2.0.229%ether2  main  120
mikrotik3: DAr 10.2.10.0/24  10.2.0.233%ether2  main  120
```

pve01 té de gateway mikrotik0, així que també respon bé.

## 3. Proves de la VPN

Evidències: `docs/evidencies/ansible-wireguard.txt` (les dues execucions) i `docs/evidencies/vpn-proves.txt` (`automation/scripts/validate_vpn.sh` + proves manuals).

| Prova | Resultat |
|---|---|
| 1a execució de `configure_wireguard.yml` | mikrotik0 `changed=6` (interfície, adreça, peer, regla input, 3 xarxes, 3 regles forward), fitxer del client creat |
| 2a execució | `changed=0` a localhost i a mikrotik0. Continua havent-hi 1 interfície, 1 adreça, 1 peer, 5 regles, 3 xarxes i 1 reenviament UDP |
| Handshake | `last-handshake` de pocs segons, `current-endpoint-address=10.0.2.2` (el NAT de VirtualBox) |
| Ping al túnel (10.2.10.1) | 0% pèrdua |
| Ping a pve01 (privada), 10.2.0.193 (DMZ) i 10.2.0.226 / .230 / .234 (enllaços) | 0% pèrdua |
| SSH per la VPN, directe | `root@10.2.0.133` (pve01) i `sysadmin@10.2.0.234` (mikrotik3) |
| Túnel dividit | 10.2.0.133 i 10.2.0.234 surten per `vcorp02`; 1.1.1.1, 10.2.0.1 i 10.2.3.129 surten per la wifi (`wlo1`). Internet funciona |
| Xarxa no autoritzada amb el client modificat | ping a 10.2.3.1 (planta 3): 100% pèrdua, el comptador de `vcorp-vpn-denegar` passa de 0 a 3 |
| Persistència | túnel desactivat, routers aturats i engegats amb Ansible, túnel reactivat: handshake i pings correctes |

## 4. Problemes

| Problema | Causa | Solució |
|---|---|---|
| `timeout value 30 seconds reached while trying to send command: b'/system routerboard print'` | `network_cli` no reconeixia el prompt de RouterOS pels colors i la detecció del terminal | Usuari `sysadmin+cet1024w` a l'inventari, com diu la guia de `community.routeros` (sense colors, sense detecció de terminal, 1024 columnes) |
| `host_key_checking = True` i els routers es tornen a crear (clau SSH nova) | Ansible només es connecta si la clau de mikrotik0 és a `known_hosts` | Abans de la primera execució: `ssh-keygen -R "[127.0.0.1]:2200"` i `ssh-keyscan -p 2200 127.0.0.1 >> ~/.ssh/known_hosts` |
| Avís de l'intèrpret de Python a localhost | Ansible avisa que l'ha detectat sol | `interpreter_python = auto_silent` a `ansible.cfg` |
| `apt` donava 404 i després es quedava esperant | Llista de paquets antiga i actualitzacions automàtiques d'Ubuntu en marxa | `apt update` i esperar que acabés `unattended-upgrades` |
