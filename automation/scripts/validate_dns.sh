#!/bin/bash
# Proves del DNS (BIND9 a dns01). Necessita la VPN activada (nmcli connection up vcorp02).
# S'executa des de la carpeta del projecte

DNS=10.2.0.137
D=jhoanluisaduvirifp25
SSH="ssh -F configs/ssh/ssh_config"
SORTIDA="docs/evidencies/dns-proves.txt"

mkdir -p docs/evidencies
echo "Proves DNS (delegacio 02) - $(date '+%Y-%m-%d %H:%M')" | tee "$SORTIDA"

# 1. Cada zona: SOA, NS i un registre A. "aa" = resposta autoritativa
echo "" | tee -a "$SORTIDA"
echo "===== Zones (dig des del meu PC, per la VPN) =====" | tee -a "$SORTIDA"
for prova in "$D.com websrv" "$D.lan dbsrv" "planta00.$D.lan printer" "planta01.$D.lan printer" "planta02.$D.lan printer" "planta03.$D.lan printer"; do
    zona=${prova% *}
    nom=${prova#* }
    echo "-- $zona" | tee -a "$SORTIDA"
    dig @$DNS $zona SOA +noall +answer | tee -a "$SORTIDA"
    dig @$DNS $zona NS +noall +answer | tee -a "$SORTIDA"
    dig @$DNS $nom.$zona A +noall +answer | tee -a "$SORTIDA"
    echo "flags: $(dig @$DNS $nom.$zona A | grep -oE 'flags: [a-z ]+')  servidor: $(dig @$DNS $nom.$zona A | grep -oE 'SERVER: [^ ]+')" | tee -a "$SORTIDA"
done

# 2. Domini extern: BIND el demana al reenviador (no es autoritatiu: sense "aa")
echo "" | tee -a "$SORTIDA"
echo "===== Domini extern =====" | tee -a "$SORTIDA"
dig @$DNS example.com A +noall +answer | tee -a "$SORTIDA"
echo "flags: $(dig @$DNS example.com A | grep -oE 'flags: [a-z ]+')  servidor: $(dig @$DNS example.com A | grep -oE 'SERVER: [^ ]+')" | tee -a "$SORTIDA"

# 3. Transferencia de zona: ha de fallar (allow-transfer none)
echo "" | tee -a "$SORTIDA"
echo "===== Transferencia de zona (AXFR) =====" | tee -a "$SORTIDA"
dig @$DNS $D.lan AXFR | grep -E 'Transfer failed|XFR size|SOA' | tee -a "$SORTIDA"

# 4. Un client per segment (d'un en un): que rep el DNS per DHCP i que resol
echo "" | tee -a "$SORTIDA"
echo "===== Clients (un per segment) =====" | tee -a "$SORTIDA"
for prova in "websrv planta00" "dbsrv planta00" "conserge1 planta00" "pc-pl1 planta01" "pc-pl2 planta02" "pc-pl3 planta03" "pc-direccio planta03"; do
    vm=${prova% *}
    planta=${prova#* }
    mac=$(grep -P "^$vm\t" configs/address-plan.tsv | cut -f4)
    echo "" | tee -a "$SORTIDA"
    echo "--- $vm" | tee -a "$SORTIDA"
    VBoxManage startvm "$vm" --type headless >/dev/null 2>&1

    # la IP la miro al lease de Kea
    ip=""
    for i in $(seq 1 36); do
        sleep 5
        ip=$($SSH dhcp01 "grep -i ',$mac,' /var/lib/kea/kea-leases4.csv | tail -1 | cut -d, -f1")
        [ -n "$ip" ] && $SSH "$ip" true 2>/dev/null && break
    done

    $SSH "$ip" "echo \"ip: \$(hostname -I)\"; grep -E 'nameserver|search|domain' /etc/resolv.conf; for n in dbsrv.$D.lan printer.$planta.$D.lan websrv.$D.com example.com; do echo \"\$n -> \$(getent ahostsv4 \$n | head -1 | cut -d' ' -f1)\"; done" | tee -a "$SORTIDA"

    VBoxManage controlvm "$vm" acpipowerbutton >/dev/null 2>&1
    for i in $(seq 1 24); do
        VBoxManage showvminfo "$vm" --machinereadable | grep -q 'VMState="poweroff"' && break
        sleep 5
    done
done
