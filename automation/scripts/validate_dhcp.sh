#!/bin/bash
# Proves del DHCP: engega un client per LAN (d'un en un), mira el lease a Kea
# i la configuracio que ha rebut el client, i l'apaga.
# Necessita la VPN activada (nmcli connection up vcorp02). Des de la carpeta del projecte.

SSH="ssh -F configs/ssh/ssh_config"
SORTIDA="docs/evidencies/dhcp-proves.txt"
# un client per xarxa: els que tenen reserva i els que van al pool
CLIENTS="websrv dbsrv expo1 conserge1 pc-pl1 pc-pl2 pc-pl3 pc-direccio"

echo "" | tee -a "$SORTIDA"
echo "===== Un client per LAN - $(date '+%Y-%m-%d %H:%M') =====" | tee -a "$SORTIDA"

for vm in $CLIENTS; do
    mac=$(grep -P "^$vm\t" configs/address-plan.tsv | cut -f4)
    esperada=$(grep -P "^$vm\t" configs/address-plan.tsv | cut -f3)
    echo "" | tee -a "$SORTIDA"
    echo "--- $vm (MAC $mac, IP del pla: $esperada)" | tee -a "$SORTIDA"

    VBoxManage startvm "$vm" --type headless >/dev/null 2>&1

    # espero que surti el lease a Kea (maxim 3 minuts)
    ip=""
    for i in $(seq 1 36); do
        ip=$($SSH dhcp01 "grep -i ',$mac,' /var/lib/kea/kea-leases4.csv | tail -1 | cut -d, -f1")
        [ -n "$ip" ] && break
        sleep 5
    done

    if [ -z "$ip" ]; then
        echo "ERROR: $vm no ha rebut adreça" | tee -a "$SORTIDA"
    else
        echo "lease a Kea: $($SSH dhcp01 "grep -i ',$mac,' /var/lib/kea/kea-leases4.csv | tail -1 | cut -d, -f1,2,6,9")" | tee -a "$SORTIDA"
        # espero que el ssh del client estigui a punt
        for i in $(seq 1 24); do $SSH "$ip" true 2>/dev/null && break; sleep 5; done
        $SSH "$ip" "echo \"hostname: \$(hostname)\"; ip -4 -br addr show enp0s3; ip route | grep default; grep nameserver /etc/resolv.conf; grep -h domain /etc/resolv.conf" | tee -a "$SORTIDA"
    fi

    VBoxManage controlvm "$vm" acpipowerbutton >/dev/null 2>&1
    for i in $(seq 1 24); do
        VBoxManage showvminfo "$vm" --machinereadable | grep -q 'VMState="poweroff"' && break
        sleep 5
    done
done
