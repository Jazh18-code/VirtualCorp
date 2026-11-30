#!/bin/bash
# Proves de la VPN WireGuard (delegacio 02). El tunel vcorp02 ha d'estar activat:
#   nmcli connection up vcorp02
# S'executa des de la carpeta del projecte

SORTIDA="docs/evidencies/vpn-proves.txt"
SSH="ssh -F configs/ssh/ssh_config"
SSH_VPN="ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=10 -i $HOME/.ssh/vcorp_sysadmin"

mkdir -p docs/evidencies
echo "Proves VPN WireGuard (delegacio 02) - $(date '+%Y-%m-%d %H:%M')" | tee "$SORTIDA"

echo "" | tee -a "$SORTIDA"
echo "===== mikrotik0: interficie, peer i handshake =====" | tee -a "$SORTIDA"
# la clau publica la retallo, no cal a l'evidencia
$SSH mikrotik0 "/system resource print; /interface wireguard print; /ip address print where interface=wg-vcorp; /interface wireguard peers print detail" \
    | tr -d '\r' | grep -E 'uptime|name=|listen-port|10.2.10|comment|;;;|allowed-address|current-endpoint|last-handshake|rx=' \
    | sed -E 's/(public-key=")[^"]*"/\1...retallada"/' | tee -a "$SORTIDA"

echo "" | tee -a "$SORTIDA"
echo "===== mikrotik0: tallafoc =====" | tee -a "$SORTIDA"
$SSH mikrotik0 "/ip firewall filter print stats; /ip firewall address-list print" | tr -d '\r' | tee -a "$SORTIDA"

echo "" | tee -a "$SORTIDA"
echo "===== Ruta de tornada cap al tunel (apresa per RIP) =====" | tee -a "$SORTIDA"
for r in mikrotik1 mikrotik2 mikrotik3; do
    echo "$r: $($SSH $r '/ip route print where dst-address=10.2.10.0/24' | tr -d '\r' | grep 10.2.10)" | tee -a "$SORTIDA"
done

echo "" | tee -a "$SORTIDA"
echo "===== Ping des del client a cada xarxa autoritzada =====" | tee -a "$SORTIDA"
# tunel, privada (pve01), DMZ (mikrotik0), enllaços (mikrotik1, 2 i 3)
for ip in 10.2.10.1 10.2.0.133 10.2.0.193 10.2.0.226 10.2.0.230 10.2.0.234; do
    echo "ping $ip: $(ping -c 3 -W 2 -q $ip | grep 'packet loss')" | tee -a "$SORTIDA"
done

echo "" | tee -a "$SORTIDA"
echo "===== SSH per la VPN (directe, sense saltar per mikrotik0) =====" | tee -a "$SORTIDA"
echo "pve01 (10.2.0.133): $($SSH_VPN root@10.2.0.133 'hostname')" | tee -a "$SORTIDA"
echo "mikrotik3 (10.2.0.234): $($SSH_VPN sysadmin@10.2.0.234 ':put [/system identity get name]' | tr -d '\r')" | tee -a "$SORTIDA"

echo "" | tee -a "$SORTIDA"
echo "===== Tunel dividit: per on surt cada desti =====" | tee -a "$SORTIDA"
for d in 10.2.0.133 10.2.0.234 1.1.1.1 10.2.0.1 10.2.3.129; do
    echo "$d -> $(ip -o route get $d | grep -oE 'dev [^ ]+')" | tee -a "$SORTIDA"
done
echo "ping 1.1.1.1 (internet directe): $(ping -c 3 -W 2 -q 1.1.1.1 | grep 'packet loss')" | tee -a "$SORTIDA"
