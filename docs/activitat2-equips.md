# Activitat 2 - Plantilles Debian i desplegament dels equips

Delegació 02 (10.2.0.0/16) - Jhoan Luis Aduviri Zambrana

En aquesta activitat he creat dues plantilles Debian i he desplegat a partir d'elles els servidors, les impressores i els ordinadors de la delegació amb clons enllaçats de VirtualBox. També he instal·lat Proxmox VE a `pve01`. Tot es fa amb scripts Bash i dos targets del Makefile, sense tocar res a mà durant les instal·lacions.

El disseny de xarxa actualitzat és al PDF [disseny-xarxa-delegacio02.pdf](disseny-xarxa-delegacio02.pdf).

## 1. Requisits del PC

- VirtualBox amb `VBoxManage`, `make`, `curl`, `ssh` (com a l'activitat 1).
- `xorriso` (el fa servir l'eina de Proxmox per preparar la ISO): `sudo apt install xorriso`
- Virtualització VT-x activada a la BIOS. Al meu portàtil (ASUS) també he hagut de desactivar el Secure Boot perquè VirtualBox pugui carregar el seu mòdul.
- Els routers desplegats (`make deploy-routers`), perquè pve01 surt a internet per mikrotik0.
- Copiar `.env.example` a `.env` i posar-hi la contrasenya a `VCORP_PASSWORD` (no es puja a GitHub, `.env` està al `.gitignore`).

```bash
cp .env.example .env      # i posar VCORP_PASSWORD
make deploy-routers
make create_templates
make deploy_equipment
make validate_equipment
```

## 2. Versions fixes

Les versions, els fitxers, les URL i els sha256 estan a `.env.example` (variables del Makefile). Els scripts no busquen mai "l'última versió": si la URL falla o el sha256 no coincideix, s'aturen.

| Què | Versió | Variable | URL |
|---|---|---|---|
| Debian netinst | 13.7.0 amd64 | `DEBIAN_VERSION`, `DEBIAN_ISO_URL`, `DEBIAN_ISO_SHA256` | https://cdimage.debian.org/debian-cd/13.7.0/amd64/iso-cd/debian-13.7.0-amd64-netinst.iso |
| Proxmox VE | 9.2-1 | `PROXMOX_VERSION`, `PROXMOX_ISO_URL`, `PROXMOX_ISO_SHA256` | https://fr.cdn.proxmox.com/iso/proxmox-ve_9.2-1.iso |
| proxmox-auto-install-assistant | 9.2.1 | `PVE_ASSISTANT_VERSION`, `PVE_ASSISTANT_URL`, `PVE_ASSISTANT_SHA256` | repositori pve-no-subscription de Proxmox |

**Per què no faig servir `download.proxmox.com` per a la ISO:** la URL de l'enunciat dona error de certificat (`no alternative certificate subject name matches target hostname`). Ho he mirat amb `openssl s_client`: `download.proxmox.com` apunta al CDN `fr.cdn.proxmox.com` i el certificat que dona no inclou `download.proxmox.com`. És un problema del servidor de Proxmox. He canviat la URL a `fr.cdn.proxmox.com` (també oficial, i sí que surt al certificat) i he comprovat que el sha256 és el mateix que publica la web oficial de Proxmox.

L'eina `proxmox-auto-install-assistant` la baixo del repositori de Proxmox (per http, com fa apt). He comprovat la firma GPG del repositori amb la clau oficial de Proxmox i el sha256 del paquet, i el poso fix a la configuració.

### Com actualitzar una versió

1. Crear una branca: `git checkout -b actualitzar-debian-13.8`
2. Canviar les variables a `.env.example` (versió, URL i sha256 de la pàgina oficial).
3. Provar `make create_templates` i `make deploy_equipment` en un entorn de proves.
4. Comprovar amb `make validate_equipment` que tot funciona.
5. Només llavors fer el merge a `main`.

## 3. Plantilles Debian (`make create_templates`)

Script: `infrastructure/bash/create_templates.sh`

| Plantilla | Per a | Paquets | Disc | Fitxer de respostes |
|---|---|---|---|---|
| `tpl-debian-server` | servidors del CPD, DMZ i impressores | sistema base, ssh, sudo | 8 GB dinàmic | `configs/debian/preseed-server.cfg` |
| `tpl-debian-desktop` | expositors, consergeria i PCs de les plantes | el mateix + xorg, sddm, LXQt (lxqt-core, qterminal) i Falkon | 12 GB dinàmic | `configs/debian/preseed-desktop.cfg` |

Sense Firefox, sense ofimàtica i sense paquets recomanats (`install-recommends false`) perquè ocupin poc.

Com funciona:

1. Descarrega la ISO de Debian i comprova el sha256.
2. Crea la VM amb una targeta NAT (només durant la instal·lació, per baixar paquets).
3. `VBoxManage unattended install` fa la instal·lació desatesa amb el meu preseed. VirtualBox posa l'usuari, la contrasenya i el nom al preseed.
4. Al final de la instal·lació s'executa `configs/debian/postinstall.sh` dins del sistema nou:
   - posa la clau del professor (`vcorp_auditor.pub`) i la meva (`vcorp_sysadmin.pub`) a `/home/sysadmin/.ssh/authorized_keys`
   - `sudo` sense contrasenya per a `sysadmin` i ssh només amb clau
   - DHCP a `enp0s3` i `enp0s8`
   - un servei (`vcorp-arrencada`) que a cada arrencada posa de hostname el nom de la VM i crea les claus ssh del servidor si no n'hi ha
5. Quan acaba, la VM s'apaga sola. El script l'engega un moment amb ssh redirigit al port 2222 i comprova els paquets, les claus i el DHCP. El resultat es guarda a `docs/evidencies/plantilla-*.txt`.
6. La deixa neta per clonar (esborra les claus ssh del servidor i el `machine-id`, perquè cada clon tingui els seus), treu el NAT i fa la snapshot `base`.

La clau del professor és `configs/ssh/vcorp_auditor.pub`. A l'enunciat surt com `vcorp-auditor.pub` (amb guió), però al repositori del professor es diu amb guió baix i no l'he canviat de nom per no modificar-la.

## 4. Desplegament dels equips (`make deploy_equipment`)

Script: `infrastructure/bash/deploy_equipment.sh`. La llista d'equips és a `configs/equipment.conf` (una línia per màquina). Per afegir un equip només cal afegir una línia.

Per a cada equip:

1. `VBoxManage clonevm <plantilla> --snapshot base --options link`: clon enllaçat, comparteix el disc de la plantilla i només guarda els canvis.
2. Posa la RAM, les CPU i la targeta en mode xarxa interna (sense NAT).
3. Posa el nom de la VM a la BIOS virtual (`DmiSystemProduct`). El servei `vcorp-arrencada` el llegeix i el posa de hostname, així cada clon es diu com la seva VM sense tocar-lo a mà.
4. L'engega, espera 75 segons i l'apaga amb el botó ACPI. Si s'apaga sol vol dir que Debian ha arrencat bé. Ho apunta a `docs/evidencies/arrencada-equips.txt` i fa una captura de pantalla de `websrv` i `expo1`.

Al final crida `deploy_pve.sh` per a pve01.

### Màquines i xarxes internes

| Màquina | Plantilla | RAM | Xarxa interna |
|---|---|---|---|
| websrv | server | 1 GB | dmz |
| dbsrv, infosrv | server | 1 GB | privada |
| printer0 / printer1 / printer2 / printer3 | server | 512 MB | pl0 / pl1 / pl2 / pl3 |
| expo1-4, conserge1, conserge2 | desktop | 1 GB | pl0 |
| pc-pl1 / pc-pl2 / pc-pl3 | desktop | 1 GB | pl1 / pl2 / pl3 |
| pc-direccio | desktop | 1 GB | pl3_direccio |
| pve01 | ISO Proxmox | 6 GB | privada (IP fixa 10.2.0.133) |
| mikrotik0 | CHR | 256 MB | NAT (ether1), rt0_1, dmz, privada |
| mikrotik1 | CHR | 256 MB | rt0_1, rt1_2, pl0 |
| mikrotik2 | CHR | 256 MB | rt1_2, rt2_3, pl1, pl2 |
| mikrotik3 | CHR | 256 MB | rt2_3, pl3, pl3_direccio |

He canviat els noms de les xarxes dels routers als de l'enunciat (`rt0_1`, `rt1_2`, `rt2_3`, `pl3_direccio`) i els he tornat a desplegar.

Decisions:
- Un PC per planta i un per a direcció (no un per persona): serveix per provar la xarxa i el meu PC no té memòria per a més. Per afegir-ne és una línia a `equipment.conf`.
- Els servidors web i de dades de cada projecte de desenvolupament no els creo a VirtualBox: aniran com a màquines virtuals dins de pve01 (és el servidor de processos).
- Totes les màquines (menys pve01) estan en DHCP. Com que encara no hi ha servidor DHCP, ara no tenen IP; les IPs fixes de l'enunciat es donaran amb reserves DHCP a la propera activitat.

## 5. pve01 - Proxmox VE

Script: `infrastructure/bash/deploy_pve.sh` (el crida `deploy_equipment.sh`).

1. Baixa l'eina oficial `proxmox-auto-install-assistant` (comprova el sha256) i la descomprimeix a `artifacts/tools`.
2. Fa l'`answer.toml` a partir de `configs/proxmox/answer.toml`, posant-hi la contrasenya del `.env` i les dues claus ssh. El valida amb `validate-answer`.
3. Baixa la ISO de Proxmox (comprova el sha256) i amb `prepare-iso --fetch-from iso` en fa una de nova amb les respostes a dins.
4. Crea la VM i l'engega. Com que el disc està buit arrenca del DVD i s'instal·la sol. Quan acaba reinicia i ja arrenca del disc.
5. Espera fins que pot entrar per ssh (saltant pel mikrotik0) i treu el DVD.

Configuració de l'`answer.toml`:

| Paràmetre | Valor |
|---|---|
| Nom | pve01.virtualcorp.local |
| IP | 10.2.0.133/26 (estàtica) |
| Gateway i DNS | 10.2.0.129 (mikrotik0) |
| Disc | ext4 (Proxmox crea LVM-thin `local-lvm` per a les VMs), sense ZFS |
| Accés | root amb contrasenya del `.env` i les claus del professor i meva a `root-ssh-keys` |

Recursos de la VM:

| | Valor | Per què |
|---|---|---|
| vCPU | 4 | El meu PC en té 8 (fils) |
| RAM | 6 GB | L'enunciat diu 8 GB, però el meu PC té 14 GB. Amb 8 per a Proxmox no quedava prou per a Ubuntu, els routers i la resta |
| Disc | 64 GB dinàmic | Només ocupa el que s'escriu (el meu disc va just) |
| Virtualització anidada | `--nested-hw-virt on` | Perquè KVM funcioni dins de Proxmox |
| Xarxa | xarxa interna `privada` | Sense NAT |

Per entrar: `ssh -F configs/ssh/ssh_config pve01`. La web de Proxmox és `https://10.2.0.133:8006` (des de la xarxa de la delegació).

## 6. Espai de disc

El meu Ubuntu només té 30 GB (15 lliures), així que he anat amb compte:
- Discos dinàmics: només ocupen el que s'escriu. `discard on` + `fstrim` a la plantilla per alliberar l'espai que no es fa servir.
- Clons enllaçats: cada clon només guarda els seus canvis (pocs MB).
- Les ISO s'esborren després de fer-les servir. Si cal tornar a crear-ho tot, els scripts les tornen a baixar i a comprovar.

## 7. Proves (`make validate_equipment`)

Script: `automation/scripts/validate_equipment.sh`. Comprova les plantilles, que els equips existeixen i són clons enllaçats, a quina xarxa està connectada cada targeta (i que només mikrotik0 té NAT) i, a pve01, la IP, la virtualització anidada, l'emmagatzematge, les claus i el ping als routers i a internet.

Resultat (`docs/evidencies/validacio-equips.txt`):

| Prova | Resultat |
|---|---|
| Plantilles `tpl-debian-server` i `tpl-debian-desktop` amb la snapshot `base` | OK |
| Components de les plantilles (`docs/evidencies/plantilla-*.txt`) | Server: Debian 13, ssh, sudo, 251 paquets, 1 GB. Desktop: + LXQt, Falkon, sddm, sense Firefox ni LibreOffice, 1,9 GB |
| Els 17 equips existeixen amb el seu nom | OK |
| Clons enllaçats (el disc de cada equip és "differencing") | OK als 17 |
| Arrencada de cada equip (`docs/evidencies/arrencada-equips.txt`) | Els 17 arrenquen i s'apaguen bé |
| Hostname de cada clon | OK, agafa el nom de la VM (captura `pantalla-websrv.png`) |
| Escriptori LXQt | OK, surt el login de sddm amb la sessió LXQt (captura `pantalla-expo1.png`) |
| Xarxes: cada targeta al seu switch intern | OK |
| Només mikrotik0 té NAT | OK. Les plantilles no tenen cap targeta |
| Claus ssh a sysadmin (professor + meva) | OK a les plantilles, i els clons les hereten |
| pve01: Proxmox | pve-manager 9.2.2 |
| pve01: IP | 10.2.0.133/26 a `vmbr0`, gateway 10.2.0.129 |
| pve01: virtualització anidada | 4 de 4 CPU amb `vmx`, existeix `/dev/kvm` i el mòdul `kvm_intel` carregat |
| pve01: emmagatzematge | `local` (dir) i `local-lvm` (LVM-thin), sense ZFS |
| pve01: claus de root | professor i meva (la `ssh-rsa root@pve01` la posa Proxmox per al clúster) |
| pve01: ping a mikrotik0-3 i a 1.1.1.1 | 0% de pèrdua |

No es prova la connectivitat entre la resta d'equips perquè encara no hi ha DHCP (ho diu l'enunciat). Les claus dels clons no es poden provar per ssh per aquest motiu, però surten de la plantilla, on sí que s'han comprovat.

Nota: a mikrotik1, 2 i 3 la targeta 1 (ether1) queda connectada al mateix switch que la 2. Ho fa el script del professor (`configure_final_network`) quan treu el NAT del bootstrap. No té IP i no afecta.

## 8. Incidències

| # | Problema | Causa | Solució |
|---|---|---|---|
| 1 | VirtualBox no engegava màquines: `/dev/vboxdrv does not exist` | El Secure Boot s'havia tornat a activar | Desactivar-lo a la BIOS |
| 2 | Només 15 GB lliures al disc | La partició d'Ubuntu és de 30 GB | Discos dinàmics, `discard` + `fstrim`, clons enllaçats i esborrar les ISO després d'usar-les |
| 3 | `curl` a `download.proxmox.com`: error de certificat | El CDN de Proxmox dona un certificat sense aquest nom | URL de `fr.cdn.proxmox.com` (oficial), comprovant el sha256 amb la web de Proxmox |
| 4 | L'evidència de la plantilla server sortia buida | El port 22 ja responia però el ssh encara no deixava entrar; amb `set -e` el bloc es tallava sense avisar | Abans de comprovar res, provo d'entrar per ssh fins que funciona (màxim 2 minuts). He tornat a crear la plantilla |
| 5 | `TOML parse error at line 2` a l'answer.toml | El `sed` posava les claus on trobava la marca, i la marca també sortia en un comentari de la línia 2 | Ara la marca ha de ser tota la línia (`/^__CLAUS_SSH__$/`) i l'he tret dels comentaris |
| 6 | Després de l'error 5 el script va continuar i va crear pve01 sense ISO | `proxmox-auto-install-assistant` no torna codi d'error quan falla | Miro si la sortida diu "Error" i si la ISO preparada existeix abans de continuar |
| 7 | No podia treure el DVD de pve01: `VERR_PDM_MEDIA_LOCKED` | Proxmox bloqueja el lector des de dins | `--forceunmount` |
| 8 | La prova deia "8 CPU amb vmx" i pve01 en té 4 | A `/proc/cpuinfo` hi ha dues línies amb "vmx" per CPU | Compto només les línies `flags` |
