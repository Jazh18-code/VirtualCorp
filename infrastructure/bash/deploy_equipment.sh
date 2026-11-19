#!/usr/bin/env bash
# Desplega els servidors, impressores i ordinadors (clons enllaçats de les plantilles)
# i despres el pve01 (Proxmox), que te el seu propi script
# Us: make deploy_equipment

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

LLISTA="$CONFIGS_DIR/equipment.conf"
EVIDENCIES="$PROJECT_ROOT/docs/evidencies"
REGISTRE="$EVIDENCIES/arrencada-equips.txt"

# Les plantilles han d'existir amb la snapshot "base"
for tpl in tpl-debian-server tpl-debian-desktop; do
    if ! "$VBOXMANAGE_BIN" snapshot "$tpl" list 2>/dev/null | grep -q "Name: base"; then
        log_err "Falta la plantilla '$tpl'. Executa primer: make create_templates"
        exit 1
    fi
done

# Arrenca la VM, espera i l'apaga amb el boto ACPI.
# Si s'apaga sola vol dir que Debian ha arrencat be (la BIOS o el grub no fan cas de l'ACPI)
provar_arrencada() {
    local nom="$1"

    "$VBOXMANAGE_BIN" startvm "$nom" --type headless
    sleep 75

    # captura de pantalla d'un servidor i d'un escriptori com a evidencia
    if [ "$nom" = "websrv" ] || [ "$nom" = "expo1" ]; then
        "$VBOXMANAGE_BIN" controlvm "$nom" screenshotpng "$EVIDENCIES/pantalla-$nom.png"
    fi

    "$VBOXMANAGE_BIN" controlvm "$nom" acpipowerbutton
    if esperar_apagada "$nom" 120; then
        log_ok "'$nom' arrenca correctament"
        echo "$nom: arrenca i s'apaga correctament" >> "$REGISTRE"
    else
        log_err "'$nom' no respon, l'apago a la forca"
        "$VBOXMANAGE_BIN" controlvm "$nom" poweroff
        echo "$nom: ERROR, no ha arrencat be" >> "$REGISTRE"
    fi
}

# Us: crear_equip <nom> <plantilla> <ram> <cpus> <xarxa>
crear_equip() {
    local nom="$1"
    local plantilla="tpl-debian-$2"
    local ram="$3"
    local cpus="$4"
    local xarxa="$5"

    if "$VBOXMANAGE_BIN" showvminfo "$nom" &>/dev/null; then
        log_warn "'$nom' ja existeix. S'omet."
        return 0
    fi

    log_info "Creant '$nom' ($plantilla, ${ram}MB, xarxa $xarxa)"

    # clon enllaçat: comparteix el disc de la plantilla i nomes guarda els canvis
    "$VBOXMANAGE_BIN" clonevm "$plantilla" --snapshot base --options link \
        --name "$nom" --groups "$VM_EQUIPMENT_GROUP" --register

    # nomes xarxa interna, sense NAT
    "$VBOXMANAGE_BIN" modifyvm "$nom" --memory "$ram" --cpus "$cpus" \
        --nic1 intnet --intnet1 "$xarxa" --cableconnected1 on

    # el nom de la VM va a la BIOS virtual i el clon el posa de hostname quan arrenca
    "$VBOXMANAGE_BIN" setextradata "$nom" "VBoxInternal/Devices/pcbios/0/Config/DmiSystemProduct" "$nom"

    provar_arrencada "$nom"
}

mkdir -p "$EVIDENCIES"
echo "Prova d'arrencada dels equips - $(date '+%Y-%m-%d %H:%M')" > "$REGISTRE"

# llegeixo la llista pel descriptor 3 perque VBoxManage no es mengi les linies
while read -r nom plantilla ram cpus xarxa <&3; do
    # salto comentaris i linies buides
    if [ -z "$nom" ] || [[ "$nom" == \#* ]]; then
        continue
    fi
    crear_equip "$nom" "$plantilla" "$ram" "$cpus" "$xarxa"
done 3< "$LLISTA"

# Proxmox
"$SCRIPT_DIR/deploy_pve.sh"

log_info "=========================================="
log_info "[+] Equips desplegats correctament."
log_info "=========================================="
