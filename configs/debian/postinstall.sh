#!/bin/bash
# S'executa al final de la instal·lacio de Debian, dins del sistema nou (in-target)
# El create_templates.sh hi posa les claus publiques (la marca en majuscules) abans d'instal·lar

# 1. Claus ssh de sysadmin: la del profe (auditor) i la meva
mkdir -p /home/sysadmin/.ssh
cat > /home/sysadmin/.ssh/authorized_keys <<'EOF'
__CLAUS_SSH__
EOF
chmod 700 /home/sysadmin/.ssh
chmod 600 /home/sysadmin/.ssh/authorized_keys
chown -R sysadmin:sysadmin /home/sysadmin/.ssh

# 2. sudo sense contrasenya per a sysadmin
echo "sysadmin ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/sysadmin
chmod 440 /etc/sudoers.d/sysadmin

# 3. ssh nomes amb clau, sense contrasenya
echo "PasswordAuthentication no" > /etc/ssh/sshd_config.d/vcorp.conf

# 4. DHCP a les dues primeres targetes de VirtualBox (enp0s3 i enp0s8)
cat > /etc/network/interfaces <<'EOF'
source /etc/network/interfaces.d/*

auto lo
iface lo inet loopback

allow-hotplug enp0s3
iface enp0s3 inet dhcp

allow-hotplug enp0s8
iface enp0s8 inet dhcp
EOF

# 5. A cada arrencada: hostname = nom de la VM i claus ssh del servidor si no n'hi ha
#    (el deploy posa el nom de la VM al camp "product" de la BIOS virtual)
cat > /usr/local/sbin/vcorp-arrencada.sh <<'EOF'
#!/bin/bash
NOM=$(cat /sys/class/dmi/id/product_name)
if [ "$NOM" != "VirtualBox" ] && [ "$NOM" != "$(hostname)" ]; then
    echo "$NOM" > /etc/hostname
    hostname "$NOM"
    sed -i "s/^127.0.1.1.*/127.0.1.1\t$NOM/" /etc/hosts
fi
ssh-keygen -A
EOF
chmod 755 /usr/local/sbin/vcorp-arrencada.sh

cat > /etc/systemd/system/vcorp-arrencada.service <<'EOF'
[Unit]
Description=VirtualCorp: hostname i claus ssh del clon
Before=network-pre.target ssh.service
Wants=network-pre.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/vcorp-arrencada.sh

[Install]
WantedBy=multi-user.target
EOF
systemctl enable vcorp-arrencada.service

# 6. Script per deixar la plantilla neta abans de clonar-la
#    (cada clon ha de tenir machine-id i claus ssh propies)
cat > /usr/local/sbin/vcorp-preparar-plantilla.sh <<'EOF'
#!/bin/bash
apt-get clean
rm -f /etc/ssh/ssh_host_*
truncate -s 0 /etc/machine-id
rm -f /var/lib/dbus/machine-id
fstrim -av
poweroff
EOF
chmod 755 /usr/local/sbin/vcorp-preparar-plantilla.sh

# per ocupar menys
apt-get clean
rm -f /root/postinstall.sh
