#!/bin/bash
# ========================================================
# Hyperion Automated Installer Script
# Author: ChatGPT & Zachary Albertyn 2025
# Description: Complete Arch Linux + Hyprland + Nvidia + Apps + Configs + KVM Setup
# ========================================================

set -euo pipefail

# Colors
YELLOW="\033[1;33m"
GREEN="\033[0;32m"
RESET="\033[0m"

# --------------------------------------------------------
# Step 0: Initial checks
# --------------------------------------------------------
echo -e "${YELLOW}Step 0: Internet & Installer Confirmation${RESET}"
read -p "Proceed with Hyperion installer? (y/n): " proceed
if [[ ! $proceed =~ ^[Yy]$ ]]; then exit; fi
ping -c 2 archlinux.org >/dev/null 2>&1 || { echo "Internet check failed!"; exit 1; }

# --------------------------------------------------------
# Step 1: Time Sync
# --------------------------------------------------------
echo -e "${YELLOW}Step 1: Set system time zone${RESET}"
timedatectl set-ntp true
ln -sf /usr/share/zoneinfo/Africa/Johannesburg /etc/localtime

# --------------------------------------------------------
# Step 2: Drive Selection & Partitioning
# --------------------------------------------------------
echo -e "${YELLOW}Step 2: Select drive to format and partition${RESET}"
lsblk
read -p "Enter drive (e.g., sda): " sda
read -p "All data on /dev/$sda will be erased. Continue? (y/n): " confirm
if [[ ! $confirm =~ ^[Yy]$ ]]; then exit; fi

# Wipe and create partitions
sgdisk -Zo /dev/$sda
sgdisk -n1:0:+512M -t1:ef00 /dev/$sda
sgdisk -n2:0:0 -t2:8300 /dev/$sda

# Format EFI and Btrfs root
mkfs.fat -F32 /dev/${sda}1
mkfs.btrfs -f /dev/${sda}2

# Create subvolumes
mount /dev/${sda}2 /mnt
btrfs su cr /mnt/@
btrfs su cr /mnt/@cache
btrfs su cr /mnt/@home
btrfs su cr /mnt/@images
btrfs su cr /mnt/@snapshots
btrfs su cr /mnt/@log
umount /mnt

# Mount subvolumes
mount -o compress=zstd:3,noatime,subvol=@ /dev/${sda}2 /mnt
mkdir -p /mnt/{boot/efi,home,.snapshots,var/{cache,log,lib/libvirt/images}}
mount -o compress=zstd:3,noatime,subvol=@cache /dev/${sda}2 /mnt/var/cache
mount -o compress=zstd:3,noatime,subvol=@home /dev/${sda}2 /mnt/home
mount -o compress=zstd:3,noatime,subvol=@images /dev/${sda}2 /mnt/var/lib/libvirt/images
mount -o compress=zstd:3,noatime,subvol=@log /dev/${sda}2 /mnt/var/log
mount -o compress=zstd:3,noatime,subvol=@snapshots /dev/${sda}2 /mnt/.snapshots
mount /dev/${sda}1 /mnt/boot/efi

# --------------------------------------------------------
# Step 3: Install Base Packages
# --------------------------------------------------------
echo -e "${YELLOW}Step 3: Install base system${RESET}"
pacstrap /mnt base linux linux-headers linux-firmware btrfs-progs vim nano git sudo networkmanager dialog wpa_supplicant intel-ucode base-devel

# Generate fstab
genfstab -U /mnt >> /mnt/etc/fstab

# Chroot
arch-chroot /mnt /bin/bash <<'EOF'
# --------------------------------------------------------
# Step 4: Essential Packages & Locale
# --------------------------------------------------------
echo -e "${YELLOW}Step 4: Essential Packages${RESET}"
pacman --noconfirm -S grub xdg-desktop-portal-wlr dialog mtools dosfstools avahi xdg-user-dirs \
xdg-utils gvfs gvfs-smb nfs-utils inetutils dnsutils bluez bluez-utils cups cups-pdf alsa-utils \
pipewire pipewire-alsa pipewire-pulse pipewire-jack wireplumber bash-completion rsync reflector \
acpi acpi_call dnsmasq openbsd-netcat ipset firewalld flatpak sof-firmware nss-mdns acpid os-prober \
ntfs-3g terminus-font duf htop ranger zip unzip xorg-xhost xorg-xwayland xf86-video-intel xf86-video-qxl \
brightnessctl pacman-contrib inxi tlp inotify-tools thermald

# Set locale
echo "en_US.UTF-8 UTF-8" > /etc/locale.gen
locale-gen
echo "LANG=en_US.UTF-8" > /etc/locale.conf

# Set hostname
echo "hyperion" > /etc/hostname

# Keyboard layout
localectl set-keymap us

# Enable essential services
systemctl enable NetworkManager bluetooth cups tlp avahi-daemon reflector.timer \
fstrim.timer firewalld acpid
systemctl mask systemd-rfkill.socket systemd-rfkill.service

EOF

# --------------------------------------------------------
# Step 5: Root & User Account
# --------------------------------------------------------
arch-chroot /mnt /bin/bash <<'EOF'
echo -e "${YELLOW}Step 5: Root and User Setup${RESET}"
# Root password
echo "Set root password:"
passwd

# Add user
read -p "Enter your username: " username
useradd -m -G wheel -s /bin/bash $username
passwd $username

# Uncomment wheel in sudoers
sed -i 's/^# %wheel/%wheel/' /etc/sudoers
EOF

# --------------------------------------------------------
# Step 6: Bootloader & Initramfs
# --------------------------------------------------------
arch-chroot /mnt /bin/bash <<'EOF'
echo -e "${YELLOW}Step 6: GRUB & Initramfs${RESET}"
grub-install --target=x86_64-efi --efi-directory=/boot/efi --bootloader-id=GRUB
grub-mkconfig -o /boot/grub/grub.cfg

# Set fonts and add btrfs binaries to mkinitcpio
sed -i 's/MODULES=()/MODULES=(btrfs)/' /etc/mkinitcpio.conf
mkinitcpio -P
EOF

# --------------------------------------------------------
# Step 7: Nvidia Drivers & GPU Switching
# --------------------------------------------------------
arch-chroot /mnt /bin/bash <<'EOF'
echo -e "${YELLOW}Step 7: Nvidia Drivers${RESET}"
pacman --noconfirm -S nvidia nvidia-utils nvidia-settings nvidia-prime libvdpau libva-vdpau-driver

# Enable DRM modeset
echo "options nvidia-drm modeset=1" > /etc/modprobe.d/nvidia.conf
mkinitcpio -P

# Update GRUB
sed -i 's/\(GRUB_CMDLINE_LINUX_DEFAULT=".*\)"/\1 nvidia_drm.modeset=1"/' /etc/default/grub
grub-mkconfig -o /boot/grub/grub.cfg

# GPU switching scripts
mkdir -p /home/$username/.local/scripts
echo -e '#!/bin/bash\nsudo prime-select intel\necho "Switched to Intel GPU."' > /home/$username/.local/scripts/use_intel.sh
echo -e '#!/bin/bash\nsudo prime-select nvidia\necho "Switched to Nvidia GPU."' > /home/$username/.local/scripts/use_nvidia.sh
echo -e '#!/bin/bash\nsudo prime-select hybrid\necho "Switched to Hybrid GPU."' > /home/$username/.local/scripts/use_hybrid.sh
chmod +x /home/$username/.local/scripts/*.sh
chown -R $username:$username /home/$username/.local
EOF

# --------------------------------------------------------
# Step 8: Main Apps
# --------------------------------------------------------
arch-chroot /mnt /bin/bash <<'EOF'
echo -e "${YELLOW}Step 8: Install Main Apps${RESET}"
packagesPacman=( pacman-contrib alacritty rofi chromium micro dunst starship neovim mpv freerdp gnome-disk-utility \
thunar thunar-volman thunar-media-tags-plugin thunar-archive-plugin mousepad ttf-font-awesome ttf-fira-sans ttf-fira-code \
ttf-firacode-nerd figlet gparted breeze breeze-gtk vlc exa python-pip python-psutil python-rich python-click \
xdg-desktop-portal-gtk pavucontrol tumbler pass qtpass libreoffice-fresh zathura file-roller mpd ncmpcpp \
thunderbird gimp inkscape blender plymouth blueman qt5-charts sddm )

packagesYay=( brave-bin pfetch bibata-cursor-theme trizen wlsunset nwg-look freedownloadmanager spotify )

_installPackagesPacman "${packagesPacman[@]}"
_installPackagesYay "${packagesYay[@]}"
EOF

# --------------------------------------------------------
# Step 9: Wallpapers, Pywal, Dotfiles, Minor Scripts
# --------------------------------------------------------
arch-chroot /mnt /bin/bash <<'EOF'
echo -e "${YELLOW}Step 9: Wallpapers, Pywal, Dotfiles, Minor Scripts${RESET}"
mkdir -p /home/$username/Pictures/Wallpapers
cp -r /home/$username/Hyperion/wallpapers/* /home/$username/Pictures/Wallpapers

# Pywal
wal -i /home/$username/Pictures/Wallpapers/default.jpg

# Copy configs
cp -r /home/$username/Hyperion/configs/* /home/$username/.config/
cp -r /home/$username/Hyperion/.gtkrc-2.0 /home/$username/
cp -r /home/$username/Hyperion/.Xresources /home/$username/
cp -r /home/$username/Hyperion/.icons /home/$username/

# Minor scripts
mkdir -p /home/$username/.local/scripts
cp -r /home/$username/Hyperion/scripts/* /home/$username/.local/scripts/
chmod +x /home/$username/.local/scripts/*.sh
chown -R $username:$username /home/$username/.local
EOF

# --------------------------------------------------------
# Step 10: KVM
# --------------------------------------------------------
arch-chroot /mnt /bin/bash <<'EOF'
echo -e "${YELLOW}Step 10: KVM Setup${RESET}"
pacman -S --noconfirm virt-manager virt-viewer qemu-full vde2 ebtables iptables-nft nftables dnsmasq bridge-utils ovmf swtpm
sed -i 's/^#unix_sock_group/unix_sock_group/' /etc/libvirt/libvirtd.conf
sed -i 's/^#unix_sock_rw_perms/unix_sock_rw_perms/' /etc/libvirt/libvirtd.conf
systemctl enable --now libvirtd
usermod -aG libvirt,kvm $username
virsh net-autostart default
EOF

# --------------------------------------------------------
# Step 11: SDDM Theme & Utilities
# --------------------------------------------------------
arch-chroot /mnt /bin/bash <<'EOF'
echo -e "${YELLOW}Step 11: SDDM Theme & Utilities${RESET}"
git clone https://github.com/keyitdev/sddm-astronaut-theme.git /usr/share/sddm/themes/sddm-astronaut-theme
tee /etc/sddm.conf <<< "[Theme]\nCurrent=astronaut-theme"
systemctl enable sddm

flatpak install -y flathub com.github.tchx84.Flatseal
flatpak install -y flathub com.discordapp.Discord

git clone https://github.com/AdnanHodzic/auto-cpufreq.git
cd auto-cpufreq && sudo ./auto-cpufreq-installer
EOF

echo -e "${GREEN}Hyperion installation complete!${RESET}"
