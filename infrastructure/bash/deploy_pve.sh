#!/usr/bin/env bash
# Instal·la pve01 amb Proxmox VE de forma desatesa (no surt de cap plantilla)
# El crida deploy_equipment.sh, pero tambe es pot executar sol

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

NOM="pve01"
RAM=6144        # 6 GB: el meu PC te 14 GB i 8 no deixava prou per a la resta
CPUS=4
DISC=65536      # 64 GB, disc dinamic (nomes ocupa el que s'escriu)

PVE_ISO="$ISO_DIR/$PROXMOX_ISO_FILENAME"
PVE_ISO_AUTO="$ISO_DIR/proxmox-ve_${PROXMOX_VERSION}-auto.iso"
TMP_DIR="$PROJECT_ROOT/artifacts/tmp"
EINA_DIR="$PROJECT_ROOT/artifacts/tools/pve-assistant"
EINA="$EINA_DIR/usr/bin/proxmox-auto-install-assistant"
SSH_PVE="ssh -F $CONFIGS_DIR/ssh/ssh_config pve01"

if "$VBOXMANAGE_BIN" showvminfo "$NOM" &>/dev/null; then
    log_warn "'$NOM' ja existeix. S'omet."
    exit 0
fi

if [ -z "$VCORP_PASSWORD" ]; then
    log_err "Falta VCORP_PASSWORD al fitxer .env"
    exit 1
fi

if ! command -v xorriso >/dev/null; then
    log_err "Falta xorriso (el necessita l'eina de Proxmox): sudo apt install xorriso"
    exit 1
fi

log_info "=========================================="
log_info "Desplegant $NOM (Proxmox VE $PROXMOX_VERSION)"
log_info "=========================================="

# 1. Eina oficial proxmox-auto-install-assistant (nomes la descomprimeixo, no cal instal·lar-la)
if [ ! -x "$EINA" ]; then
    descarregar "$PVE_ASSISTANT_URL" "$EINA_DIR/assistant.deb" "$PVE_ASSISTANT_SHA256"
    dpkg-deb -x "$EINA_DIR/assistant.deb" "$EINA_DIR"
    rm -f "$EINA_DIR/assistant.deb"
fi

# 2. answer.toml amb la contrasenya i les claus (es queda a artifacts, que no va a git)
mkdir -p "$TMP_DIR"
claus_autoritzades | sed 's/.*/    "&",/' > "$TMP_DIR/claus-toml.txt"
sed -e "s|__CONTRASENYA__|$VCORP_PASSWORD|" \
    -e "/^__CLAUS_SSH__$/r $TMP_DIR/claus-toml.txt" -e "/^__CLAUS_SSH__$/d" \
    "$CONFIGS_DIR/proxmox/answer.toml" > "$TMP_DIR/answer.toml"

# l'eina no torna error quan falla, per aixo miro si diu "Error"
if "$EINA" validate-answer "$TMP_DIR/answer.toml" 2>&1 | tee /dev/stderr | grep -q "Error"; then
    log_err "L'answer.toml no es correcte"
    rm -f "$TMP_DIR/answer.toml"
    exit 1
fi

# 3. ISO de Proxmox amb les respostes a dins
descarregar "$PROXMOX_ISO_URL" "$PVE_ISO" "$PROXMOX_ISO_SHA256"
rm -f "$PVE_ISO_AUTO"
"$EINA" prepare-iso "$PVE_ISO" --fetch-from iso --answer-file "$TMP_DIR/answer.toml" --output "$PVE_ISO_AUTO"
rm -f "$TMP_DIR/answer.toml" "$TMP_DIR/claus-toml.txt"

if [ ! -f "$PVE_ISO_AUTO" ]; then
    log_err "No s'ha creat la ISO desatesa de Proxmox"
    exit 1
fi
# el meu disc va just: la ISO original ja no cal (si cal es torna a baixar)
rm -f "$PVE_ISO"

# 4. La VM: virtualitzacio anidada activada i nomes xarxa interna "privada"
#    promisc allow-all: els contenidors de Proxmox tenen MAC propia i VirtualBox si no les descarta
"$VBOXMANAGE_BIN" createvm --name "$NOM" --ostype Debian_64 --register --groups "$VM_EQUIPMENT_GROUP"
"$VBOXMANAGE_BIN" modifyvm "$NOM" --memory "$RAM" --cpus "$CPUS" \
    --nested-hw-virt on \
    --nic1 intnet --intnet1 privada --cableconnected1 on \
    --nic-promisc1 allow-all \
    --graphicscontroller vmsvga --vram 16 --audio-enabled off \
    --boot1 disk --boot2 dvd

VM_DIR="$(dirname "$("$VBOXMANAGE_BIN" showvminfo "$NOM" --machinereadable | grep '^CfgFile=' | cut -d'"' -f2)")"
"$VBOXMANAGE_BIN" createmedium disk --filename "$VM_DIR/$NOM.vdi" --size "$DISC" --format VDI
"$VBOXMANAGE_BIN" storagectl "$NOM" --name SATA --add sata --controller IntelAhci
"$VBOXMANAGE_BIN" storageattach "$NOM" --storagectl SATA --port 0 --device 0 --type hdd \
    --medium "$VM_DIR/$NOM.vdi" --discard on --nonrotational on
"$VBOXMANAGE_BIN" storagectl "$NOM" --name IDE --add ide
"$VBOXMANAGE_BIN" storageattach "$NOM" --storagectl IDE --port 0 --device 0 --type dvddrive --medium "$PVE_ISO_AUTO"

# 5. Engego els routers (per arribar a pve01 per ssh passant pel mikrotik0)
for r in mikrotik0 mikrotik1 mikrotik2 mikrotik3; do
    "$VBOXMANAGE_BIN" startvm "$r" --type headless 2>/dev/null || true
done

# 6. Instal·lacio. El disc esta buit, aixi que arrenca del DVD i s'instal·la sol.
#    Quan acaba reinicia i ja arrenca del disc (boot1 = disk)
log_info "Instal·lant Proxmox (pot trigar 15-30 minuts)"
"$VBOXMANAGE_BIN" startvm "$NOM" --type headless

temps=0
until $SSH_PVE true 2>/dev/null; do
    sleep 30
    temps=$((temps + 30))
    if [ "$temps" -ge 3000 ]; then
        log_err "No puc entrar a $NOM per ssh despres de 50 minuts"
        exit 1
    fi
done
log_ok "Proxmox instal·lat i accessible per ssh"

# 7. Trec el DVD i esborro la ISO preparada per alliberar espai
# forceunmount perque Proxmox te el DVD bloquejat des de dins
"$VBOXMANAGE_BIN" storageattach "$NOM" --storagectl IDE --port 0 --device 0 --medium emptydrive --forceunmount
rm -f "$PVE_ISO_AUTO"

log_ok "'$NOM' desplegat"
