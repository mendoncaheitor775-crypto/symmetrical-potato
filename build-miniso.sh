#!/bin/bash
# Gera a ISO do MiniSO Server 3.0 (base Debian 12).
# Uso, dentro de um Debian 12:  sudo bash build-miniso.sh 64    (ou 32)
set -euo pipefail

[ "$(id -u)" = 0 ] || { echo "Rode com sudo."; exit 1; }
case "${1:-64}" in
  64) ARCH=amd64; KERNEL=amd64 ;;
  32) ARCH=i386;  KERNEL=686-pae ;;
  *)  echo "Use 32 ou 64"; exit 1 ;;
esac

apt-get update
apt-get install -y live-build

DIR=/root/miniso-$ARCH
mkdir -p "$DIR"; cd "$DIR"
lb clean --purge || true
rm -rf config

lb config \
  --distribution bookworm \
  --architectures "$ARCH" \
  --linux-flavours "$KERNEL" \
  --archive-areas "main contrib non-free non-free-firmware" \
  --binary-images iso-hybrid \
  --debian-installer none \
  --iso-volume "MINISO" \
  --bootappend-live "boot=live components hostname=miniso locales=en_US.UTF-8 keyboard-layouts=us"

mkdir -p config/package-lists config/hooks/normal
I=config/includes.chroot
mkdir -p $I/usr/local/bin $I/usr/share/applications $I/etc/skel/Desktop \
         $I/etc/systemd/system/nginx.service.d $I/etc/systemd/system/ssh.service.d $I/srv/www

cat > config/package-lists/miniso.list.chroot <<'EOF'
xfce4
xfce4-goodies
lightdm
network-manager
network-manager-gnome
firmware-linux
firmware-iwlwifi
firmware-realtek
calamares
calamares-settings-debian
locales-all
fonts-noto
fonts-noto-cjk
chromium
chromium-l10n
firefox-esr
synaptic
gdebi
flatpak
sudo
policykit-1-gnome
zenity
openssh-server
cockpit
nginx
mariadb-server
postgresql
redis-server
php-fpm
python3
python3-pip
python3-venv
nodejs
npm
build-essential
nasm
git
curl
wget
vim
nano
tmux
htop
btop
nmap
tcpdump
wireshark
iperf3
dnsutils
net-tools
ufw
fail2ban
rsync
samba
nfs-kernel-server
vsftpd
gparted
filezilla
remmina
vlc
gimp
libreoffice
wine
winetricks
open-vm-tools-desktop
EOF
if [ "$ARCH" = amd64 ]; then
  printf '%s\n' wine64 docker.io docker-compose qemu-system-x86 libvirt-daemon-system virt-manager \
    >> config/package-lists/miniso.list.chroot
fi

# Programas .exe de 32 bits e ajustes finais
cat > config/hooks/normal/0100-miniso.hook.chroot <<'EOF'
#!/bin/sh
set -e
if [ "$(dpkg --print-architecture)" = amd64 ]; then
  dpkg --add-architecture i386
  apt-get update
fi
DEBIAN_FRONTEND=noninteractive apt-get install -y wine32:i386
# SSH e painel web ficam desligados ate o usuario ligar (a sessao live tem senha conhecida)
systemctl disable ssh.service cockpit.socket || true
rm -f /etc/ssh/ssh_host_*
systemctl enable nginx.service
sed -i 's#root /var/www/html;#root /srv/www;#' /etc/nginx/sites-available/default
chmod 1777 /srv/www
EOF
chmod +x config/hooks/normal/0100-miniso.hook.chroot

# Servidor sempre ligado: volta sozinho se cair e a cada boot
cat > $I/etc/systemd/system/nginx.service.d/sempre.conf <<'EOF'
[Unit]
StartLimitIntervalSec=0
[Service]
Restart=always
RestartSec=3
EOF
cat > $I/etc/systemd/system/ssh.service.d/chaves.conf <<'EOF'
[Service]
ExecStartPre=
ExecStartPre=/usr/bin/ssh-keygen -A
ExecStartPre=/usr/sbin/sshd -t
EOF

cat > $I/srv/www/index.html <<'EOF'
<!doctype html><meta charset="utf-8"><title>MiniSO Server</title>
<h1>MiniSO Server is online</h1><p>Edit the files in /srv/www.</p>
EOF

# Aplicativo MiniSO Host
cat > $I/usr/local/bin/miniso-host <<'EOF'
#!/bin/sh
while true; do
  IP=$(hostname -I | awk '{print $1}')
  S=$(systemctl is-active nginx)
  A=$(zenity --list --title="MiniSO Host" --width=460 --height=360 \
      --text="Web server: $S\nAddress: http://${IP:-localhost}" \
      --column="Action" \
      "Start web server" "Stop web server" "Open website folder" "Open website" \
      "Enable SSH" "Enable web admin panel (port 9090)") || exit 0
  case "$A" in
    "Start web server") pkexec systemctl enable --now nginx ;;
    "Stop web server")  pkexec systemctl disable --now nginx ;;
    "Open website folder") thunar /srv/www & ;;
    "Open website") xdg-open http://localhost & ;;
    "Enable SSH") pkexec systemctl enable --now ssh ;;
    "Enable web admin panel (port 9090)") pkexec systemctl enable --now cockpit.socket ;;
  esac
done
EOF

# Navegador sem CORS, em perfil separado
cat > $I/usr/local/bin/miniso-nocors <<'EOF'
#!/bin/sh
exec chromium --disable-web-security --user-data-dir="$HOME/.config/chromium-nocors" "$@"
EOF
chmod +x $I/usr/local/bin/miniso-host $I/usr/local/bin/miniso-nocors

atalho() {  # arquivo nome comando icone
  printf '[Desktop Entry]\nType=Application\nName=%s\nExec=%s\nIcon=%s\nTerminal=false\nCategories=Network;\n' \
    "$2" "$3" "$4" > "$I/usr/share/applications/$1.desktop"
  install -m 755 "$I/usr/share/applications/$1.desktop" "$I/etc/skel/Desktop/$1.desktop"
}
atalho miniso-host   "MiniSO Host"            miniso-host      network-server
atalho miniso-nocors "Dev Browser (no CORS)"  "miniso-nocors %U" chromium
atalho miniso-term   "Terminal"               xfce4-terminal   utilities-terminal

# Abre o instalador sozinho quando a ISO liga (so na sessao live)
mkdir -p $I/etc/xdg/autostart
cat > $I/etc/xdg/autostart/miniso-instalar.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=Install MiniSO
Exec=sh -c "grep -q boot=live /proc/cmdline && sleep 3 && install-debian"
EOF

lb build 2>&1 | tee build.log

ISO=$(ls -1 "$DIR"/*.iso | head -n1)
SAIDA=/home/${SUDO_USER:-}/miniso-$ARCH.iso
[ -n "${SUDO_USER:-}" ] || SAIDA=/root/miniso-$ARCH.iso
cp "$ISO" "$SAIDA"
echo "PRONTO: $SAIDA"
