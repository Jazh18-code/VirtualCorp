#!/usr/bin/env bash
# Crea les dues plantilles Debian (server i desktop) amb instal·lacio desatesa
# Us: make create_templates

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

DEBIAN_ISO="$ISO_DIR/$DEBIAN_ISO_FILENAME"
TMP_DIR="$PROJECT_ROOT/artifacts/tmp"
EVIDENCIES="$PROJECT_ROOT/docs/evidencies"
PORT_SSH=2222

if [ -z "$VCORP_PASSWORD" ]; then
    log_err "Falta VCORP_PASSWORD al fitxer .env"
    exit 1
fi

SSH_PLANTILLA="ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -i $SYSADMIN_PRIVATE_KEY_FILE -p $PORT_SSH sysadmin@127.0.0.1"

# Us: crear_plantilla <nom> <preseed> <disc_MB> <ram_MB> <paquets_a_comprovar>
crear_plantilla() {
    local nom="$1"
    local preseed="$2"
    local disc_mb="$3"
    local ram="$4"
    local paquets="$5"

    # si ja existeix amb la snapshot "base" no fem res
    if "$VBOXMANAGE_BIN" snapshot "$nom" list 2>/dev/null | grep -q "Name: base"; then
        log_warn "La plantilla '$nom' ja existeix. S'omet."
        return 0
    fi
    # si existeix pero a mitges (un error abans), la tornem a fer
    if "$VBOXMANAGE_BIN" showvminfo "$nom" &>/dev/null; then
        log_warn "La plantilla '$nom' esta a mitges, l'esborro i la torno a fer"
        "$VBOXMANAGE_BIN" controlvm "$nom" poweroff 2>/dev/null || true
        sleep 3
        "$VBOXMANAGE_BIN" unregistervm "$nom" --delete
    fi

    log_info "=========================================="
    log_info "Creant plantilla: $nom"
    log_info "=========================================="

    # 1. Script de postinstal·lacio amb les claus ssh (professor + meva)
    mkdir -p "$TMP_DIR"
    claus_autoritzades > "$TMP_DIR/claus.txt"
    sed -e "/^__CLAUS_SSH__$/r $TMP_DIR/claus.txt" -e "/^__CLAUS_SSH__$/d" \
        "$CONFIGS_DIR/debian/postinstall.sh" > "$TMP_DIR/postinstall-$nom.sh"

    # 2. Crear la VM (NAT nomes durant la instal·lacio, per baixar paquets)
    "$VBOXMANAGE_BIN" createvm --name "$nom" --ostype Debian_64 --register --groups "$VM_TEMPLATES_GROUP"
    "$VBOXMANAGE_BIN" modifyvm "$nom" --memory "$ram" --cpus 2 --nic1 nat \
        --graphicscontroller vmsvga --vram 16 --audio-enabled off --boot1 disk --boot2 dvd

    local vm_dir
    vm_dir="$(dirname "$("$VBOXMANAGE_BIN" showvminfo "$nom" --machinereadable | grep '^CfgFile=' | cut -d'"' -f2)")"

    # disc dinamic: nomes ocupa el que s'escriu. discard=on perque fstrim alliberi espai
    "$VBOXMANAGE_BIN" createmedium disk --filename "$vm_dir/$nom.vdi" --size "$disc_mb" --format VDI
    "$VBOXMANAGE_BIN" storagectl "$nom" --name SATA --add sata --controller IntelAhci
    "$VBOXMANAGE_BIN" storageattach "$nom" --storagectl SATA --port 0 --device 0 --type hdd \
        --medium "$vm_dir/$nom.vdi" --discard on --nonrotational on
    "$VBOXMANAGE_BIN" storagectl "$nom" --name IDE --add ide
    "$VBOXMANAGE_BIN" storageattach "$nom" --storagectl IDE --port 0 --device 0 --type dvddrive --medium emptydrive

    # 3. Instal·lacio desatesa amb el preseed
    log_info "Instal·lant Debian a '$nom' (pot trigar 15-30 minuts)"
    "$VBOXMANAGE_BIN" unattended install "$nom" \
        --iso="$DEBIAN_ISO" \
        --user=sysadmin --password="$VCORP_PASSWORD" --full-user-name=sysadmin \
        --hostname="$nom.virtualcorp.local" \
        --time-zone=Europe/Madrid --locale=en_US --country=ES \
        --script-template="$CONFIGS_DIR/debian/$preseed" \
        --post-install-template="$TMP_DIR/postinstall-$nom.sh" \
        --start-vm=headless

    # el preseed apaga la maquina quan acaba
    if ! esperar_apagada "$nom" 3600; then
        log_err "La instal·lacio de '$nom' no ha acabat en 1 hora"
        return 1
    fi
    "$VBOXMANAGE_BIN" storageattach "$nom" --storagectl IDE --port 0 --device 0 --medium emptydrive
    log_ok "Debian instal·lat a '$nom'"

    # 4. Arrenco la plantilla per comprovar-la per ssh
    "$VBOXMANAGE_BIN" modifyvm "$nom" --natpf1 "ssh,tcp,127.0.0.1,$PORT_SSH,,22"
    "$VBOXMANAGE_BIN" startvm "$nom" --type headless
    wait_ssh 127.0.0.1 "$PORT_SSH" 300

    # el port pot respondre abans que el ssh deixi entrar: provo fins que entro de debo
    local intents=0
    until $SSH_PLANTILLA true 2>/dev/null; do
        intents=$((intents + 1))
        if [ "$intents" -ge 24 ]; then
            log_err "No puc entrar per ssh a '$nom' amb la clau de sysadmin"
            return 1
        fi
        sleep 5
    done

    log_info "Comprovant la plantilla '$nom'"
    {
        echo "Plantilla $nom - $(date '+%Y-%m-%d %H:%M')"
        echo
        $SSH_PLANTILLA "grep PRETTY_NAME /etc/os-release; echo; echo '--- usuari i sudo'; id sysadmin; sudo -n true && echo 'sudo sense contrasenya: OK'"
        echo
        echo "--- claus autoritzades a sysadmin"
        $SSH_PLANTILLA "awk '{print \$1, \$3}' ~/.ssh/authorized_keys"
        echo
        echo "--- xarxa (DHCP)"
        $SSH_PLANTILLA "grep -E 'iface|hotplug' /etc/network/interfaces; ip -4 -br addr"
        echo
        echo "--- paquets"
        for p in $paquets; do
            $SSH_PLANTILLA "dpkg -s $p >/dev/null 2>&1 && echo 'instal·lat: $p' || echo 'FALTA: $p'"
        done
        for p in firefox-esr libreoffice-core; do
            $SSH_PLANTILLA "dpkg -s $p >/dev/null 2>&1 && echo 'NO HAURIA DHI SER: $p' || echo 'no instal·lat: $p'"
        done
        echo
        echo "--- espai"
        $SSH_PLANTILLA "df -h / | tail -1; echo \"paquets: \$(dpkg -l | grep -c '^ii')\""
    } | tee "$EVIDENCIES/plantilla-$nom.txt"

    # 5. La deixo neta per clonar (machine-id i claus ssh noves a cada clon) i s'apaga sola
    $SSH_PLANTILLA "sudo /usr/local/sbin/vcorp-preparar-plantilla.sh" || true
    esperar_apagada "$nom" 120 || "$VBOXMANAGE_BIN" controlvm "$nom" poweroff

    # 6. Trec el NAT (cap maquina pot tenir NAT excepte router0) i faig la snapshot pels clons
    "$VBOXMANAGE_BIN" modifyvm "$nom" --natpf1 delete ssh
    "$VBOXMANAGE_BIN" modifyvm "$nom" --nic1 none
    "$VBOXMANAGE_BIN" snapshot "$nom" take base --description "Base per als clons enllaçats"

    rm -f "$TMP_DIR/postinstall-$nom.sh"
    log_ok "Plantilla '$nom' creada"
}

mkdir -p "$EVIDENCIES"
descarregar "$DEBIAN_ISO_URL" "$DEBIAN_ISO" "$DEBIAN_ISO_SHA256"

crear_plantilla "tpl-debian-server"  preseed-server.cfg  8192  1024 "openssh-server sudo"
crear_plantilla "tpl-debian-desktop" preseed-desktop.cfg 12288 2048 "openssh-server sudo lxqt-core falkon sddm"

# el meu disc va just: esborro la ISO (si cal es torna a baixar i comprovar)
rm -f "$DEBIAN_ISO"

log_info "=========================================="
log_info "[+] Plantilles creades correctament."
log_info "=========================================="
