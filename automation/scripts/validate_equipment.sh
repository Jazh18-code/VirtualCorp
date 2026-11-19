#!/bin/bash
# Proves de l'activitat 2: plantilles, clons enllaçats, xarxes i pve01
# S'executa des de la carpeta del projecte: make validate_equipment

SORTIDA="docs/evidencies/validacio-equips.txt"
SSH_PVE="ssh -F configs/ssh/ssh_config pve01"
EQUIPS=$(grep -v '^#' configs/equipment.conf | awk 'NF {print $1}')

mkdir -p docs/evidencies
echo "Proves activitat 2 (delegacio 02) - $(date '+%Y-%m-%d %H:%M')" | tee "$SORTIDA"

# 1. Plantilles amb la snapshot "base"
echo "" | tee -a "$SORTIDA"
echo "===== Plantilles =====" | tee -a "$SORTIDA"
for tpl in tpl-debian-server tpl-debian-desktop; do
    if VBoxManage snapshot "$tpl" list 2>/dev/null | grep -q "Name: base"; then
        echo "$tpl: OK (snapshot base)" | tee -a "$SORTIDA"
    else
        echo "$tpl: FALTA" | tee -a "$SORTIDA"
    fi
done

# 2. Equips: existeixen i son clons enllaçats (el seu disc es "differencing")
echo "" | tee -a "$SORTIDA"
echo "===== Equips i clons enllaçats =====" | tee -a "$SORTIDA"
for nom in $EQUIPS; do
    if ! VBoxManage showvminfo "$nom" &>/dev/null; then
        echo "$nom: NO EXISTEIX" | tee -a "$SORTIDA"
        continue
    fi
    disc=$(VBoxManage showvminfo "$nom" --machinereadable | grep '^"SATA-0-0"=' | cut -d'"' -f4)
    if VBoxManage showmediuminfo disk "$disc" | grep -q differencing; then
        echo "$nom: OK, clon enllaçat" | tee -a "$SORTIDA"
    else
        echo "$nom: NO es un clon enllaçat" | tee -a "$SORTIDA"
    fi
done

# 3. Xarxes de totes les VMs (nomes mikrotik0 pot tenir NAT)
echo "" | tee -a "$SORTIDA"
echo "===== Xarxes (NIC: tipus/xarxa interna) =====" | tee -a "$SORTIDA"
for nom in $(VBoxManage list vms | cut -d'"' -f2); do
    info=$(VBoxManage showvminfo "$nom" --machinereadable)
    linia="$nom:"
    for n in 1 2 3 4 5 6 7 8; do
        tipus=$(echo "$info" | grep "^nic$n=" | cut -d'"' -f2)
        [ "$tipus" = "none" ] || [ -z "$tipus" ] && continue
        xarxa=$(echo "$info" | grep "^intnet$n=" | cut -d'"' -f2)
        cable=$(echo "$info" | grep "^cableconnected$n=" | cut -d'"' -f2)
        # les NIC desconnectades dels routers no compten
        [ "$cable" = "off" ] && continue
        linia="$linia nic$n=$tipus/$xarxa"
        if [ "$tipus" = "nat" ] && [ "$nom" != "mikrotik0" ]; then
            linia="$linia (ERROR: NAT!)"
        fi
    done
    echo "$linia" | tee -a "$SORTIDA"
done

# 4. pve01
echo "" | tee -a "$SORTIDA"
echo "===== pve01 =====" | tee -a "$SORTIDA"
VBoxManage showvminfo pve01 --machinereadable | grep -E '^(memory|cpus|nested-hw-virt)=' | tee -a "$SORTIDA"

for r in mikrotik0 mikrotik1 mikrotik2 mikrotik3 pve01; do
    VBoxManage startvm "$r" --type headless 2>/dev/null && sleep 30
done

$SSH_PVE "hostname; pveversion; echo; ip -4 -br addr show vmbr0; ip route | grep default" | tee -a "$SORTIDA"

echo "-- virtualitzacio anidada" | tee -a "$SORTIDA"
# kvm_intel nomes es carrega si la CPU virtual te VT-x, i llavors existeix /dev/kvm
$SSH_PVE "echo \"CPUs amb vmx/svm: \$(grep '^flags' /proc/cpuinfo | grep -cE 'vmx|svm') de \$(nproc)\"; ls -l /dev/kvm; lsmod | grep ^kvm" | tee -a "$SORTIDA"

echo "-- emmagatzematge" | tee -a "$SORTIDA"
$SSH_PVE "pvesm status" | tee -a "$SORTIDA"

echo "-- claus ssh de root" | tee -a "$SORTIDA"
$SSH_PVE "awk '{print \$1, \$3}' /root/.ssh/authorized_keys" | tee -a "$SORTIDA"

echo "-- ping als routers i a internet" | tee -a "$SORTIDA"
for ip in 10.2.0.129 10.2.0.226 10.2.0.230 10.2.0.234 1.1.1.1; do
    resultat=$($SSH_PVE "ping -c 3 -q $ip" | grep "packet loss")
    echo "ping $ip: $resultat" | tee -a "$SORTIDA"
done
