#!/usr/bin/env bash
# Desplegament dels serveis de xarxa: contenidors dhcp01 i dns01 (Terraform)
# i despres Kea, relays i BIND9 (Ansible)
# Us: make deploy_dhcp (Kea i relays) | make deploy_dns (tot, BIND inclos)
# Abans (una sola vegada): token de Terraform a Proxmox i terraform.local.tfvars (veure el README de Terraform)

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

TF_DIR="$PROJECT_ROOT/infrastructure/terraform/proxmox"
ANSIBLE_DIR="$PROJECT_ROOT/automation/ansible"
PLANTILLA="debian-13-standard_13.6-1_amd64.tar.zst"

# dhcp -> nomes Kea i relays | dns (o res) -> tot el playbook
case "${1:-dns}" in
    dhcp) LIMIT="kea_dhcp:routeros" ;;
    *)    LIMIT="all" ;;
esac
SSH_PVE="ssh -F $CONFIGS_DIR/ssh/ssh_config pve01"

if [ ! -f "$TF_DIR/terraform.local.tfvars" ]; then
    log_err "Falta $TF_DIR/terraform.local.tfvars amb el secret del token de Proxmox"
    exit 1
fi

# 1. Routers i pve01 engegats
log_info "Engegant els routers i pve01"
(cd "$ANSIBLE_DIR" && ansible-playbook playbooks/start_routers.yml)
"$VBOXMANAGE_BIN" startvm pve01 --type headless 2>/dev/null || true

# 2. Proxmox s'administra per la VPN WireGuard
if ! ip route get 10.2.0.133 | grep -q vcorp02; then
    log_err "La VPN no esta activa: nmcli connection up vcorp02"
    exit 1
fi

log_info "Esperant l'API de Proxmox"
temps=0
until curl -sk -o /dev/null https://10.2.0.133:8006/; do
    sleep 5
    temps=$((temps + 5))
    if [ "$temps" -ge 300 ]; then
        log_err "L'API de Proxmox no respon"
        exit 1
    fi
done

# 3. Plantilla LXC de Debian 13 (nomes es baixa si no hi es)
$SSH_PVE "pveam list local | grep -q $PLANTILLA || (pveam update && pveam download local $PLANTILLA)"

# 4. Terraform: contenidors dhcp01 i dns01 i l'inventari d'Ansible. Aplico exactament el pla que es mostra
cd "$TF_DIR"
terraform init -input=false
terraform plan -input=false -var-file=terraform.local.tfvars -out=tfplan
terraform apply -input=false tfplan
rm -f tfplan

# 5. Ansible: Kea a dhcp01, relays als routers i BIND a dns01
log_info "Esperant el ssh de dhcp01"
temps=0
until ssh-keyscan -T 5 10.2.0.136 >/dev/null 2>&1; do
    sleep 5
    temps=$((temps + 5))
    if [ "$temps" -ge 120 ]; then
        log_err "No puc entrar a dhcp01 per ssh"
        exit 1
    fi
done

# si Terraform l'ha tornat a crear te una clau ssh nova: l'actualitzo a known_hosts
# (Ansible te host_key_checking = True)
ssh-keygen -R 10.2.0.136 >/dev/null 2>&1 || true
ssh-keyscan -T 5 10.2.0.136 2>/dev/null >> "$HOME/.ssh/known_hosts"

cd "$ANSIBLE_DIR"
ansible-playbook playbooks/configure_dhcp_dns.yml --limit "$LIMIT,localhost"

log_ok "Serveis desplegats"
