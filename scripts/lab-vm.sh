#!/usr/bin/env bash
# จัดการ VM ของ lab ด้วย QEMU บน Mac Apple Silicon (แทน VirtualBox/UTM)
#
#   lab-vm.sh create <name> <id> [lan|dmz] [ram_mb]   สร้าง VM จาก template (linked clone)
#   lab-vm.sh start  <name> [capture]                 บูต VM (capture = เขียน pcap ของ NIC lab)
#   lab-vm.sh stop   <name>                           ปิด VM
#   lab-vm.sh ssh    <name> [command...]              SSH เข้า VM
#   lab-vm.sh list                                    ดู VM ทั้งหมดและสถานะ
#
# <id> คือเลข 1-99 ใช้กำหนด port SSH (22200+id), MAC และ IP ทดสอบ (10.99.0.<id>)
#
# Network ของแต่ละ VM:
#   NIC 1 "mgmt0" : user-mode NAT ของ QEMU ออกเน็ตได้ (โหลดแพ็กเกจ) + SSH จาก Mac ผ่าน 127.0.0.1:222xx
#   NIC 2 "lab0"  : เครือข่ายจำลองระหว่าง VM (lab-lan หรือ lab-dmz) ผ่าน vde_switch
#                   เชื่อมกันด้วย Unix socket ในเครื่องเท่านั้น ไม่มี IP/port ออกไปเครือข่ายจริง
#                   (เทียบ Internal Network ของ VirtualBox) switch จะถูกเปิดให้เองตอน start VM
#
#   lab-vm.sh net-up | net-down                       เปิด/ปิด switch lab-lan และ lab-dmz เอง
set -euo pipefail

LAB_DIR="${LAB_DIR:-$HOME/lab}"
BASE_IMG="$LAB_DIR/iso/noble-server-cloudimg-arm64.img"
SSH_KEY="${SSH_KEY:-$HOME/.ssh/lab_ed25519}"
QEMU_SHARE="$(brew --prefix qemu)/share/qemu"
DISK_SIZE="15G"

NETS="lan dmz"
NET_DIR="$LAB_DIR/net"

# lab-lan / lab-dmz: switch แยกกัน = คนละ L2 segment
net_sock() {
  case "$1" in
    lan|dmz) echo "$NET_DIR/$1.ctl" ;;
    *) echo "unknown network: $1" >&2; exit 1 ;;
  esac
}

net_running() { [[ -f "$NET_DIR/$1.pid" ]] && kill -0 "$(cat "$NET_DIR/$1.pid")" 2>/dev/null; }

cmd_net_up() {
  mkdir -p "$NET_DIR"
  for n in $NETS; do
    if net_running "$n"; then continue; fi
    rm -rf "$NET_DIR/$n.ctl" "$NET_DIR/$n.mgmt"
    vde_switch -s "$NET_DIR/$n.ctl" -M "$NET_DIR/$n.mgmt" -d -p "$NET_DIR/$n.pid"
    echo "เปิด switch lab-$n แล้ว (pid $(cat "$NET_DIR/$n.pid"))"
  done
}

cmd_net_down() {
  for n in $NETS; do
    if net_running "$n"; then
      kill "$(cat "$NET_DIR/$n.pid")" && echo "ปิด switch lab-$n แล้ว"
    fi
    rm -rf "$NET_DIR/$n.pid" "$NET_DIR/$n.ctl" "$NET_DIR/$n.mgmt"
  done
}

vm_dir() { echo "$LAB_DIR/vms/$1"; }
conf() { grep "^$2=" "$(vm_dir "$1")/vm.conf" | cut -d= -f2; }

cmd_create() {
  local name="$1" id="$2" net="${3:-lan}" ram="${4:-1024}"
  local dir; dir="$(vm_dir "$name")"
  [[ -e "$dir" ]] && { echo "$name มีอยู่แล้ว" >&2; exit 1; }
  [[ -f "$BASE_IMG" ]] || { echo "ไม่พบ $BASE_IMG" >&2; exit 1; }
  [[ -f "$SSH_KEY.pub" ]] || { echo "ไม่พบ $SSH_KEY.pub" >&2; exit 1; }
  mkdir -p "$dir/seed"
  local hex; hex=$(printf '%02x' "$id")

  # linked clone: เขียนเฉพาะส่วนต่างลง disk.qcow2 ส่วนที่เหลืออ่านจาก template
  qemu-img create -q -f qcow2 -b "$BASE_IMG" -F qcow2 "$dir/disk.qcow2" "$DISK_SIZE"
  cp "$QEMU_SHARE/edk2-aarch64-vars.fd" "$dir/efi-vars.fd"

  cat > "$dir/vm.conf" <<EOF
id=$id
net=$net
ram=$ram
ssh_port=$((22200 + id))
mac_mgmt=52:54:00:00:00:$hex
mac_lab=52:54:00:10:00:$hex
EOF

  cat > "$dir/seed/meta-data" <<EOF
instance-id: $name
local-hostname: $name
EOF

  cat > "$dir/seed/user-data" <<EOF
#cloud-config
hostname: $name
users:
  - name: lab
    shell: /bin/bash
    sudo: ALL=(ALL) NOPASSWD:ALL
    ssh_authorized_keys:
      - $(cat "$SSH_KEY.pub")
ssh_pwauth: false
package_update: true
packages: [net-tools, tcpdump, nmap, dnsutils, curl, traceroute]
EOF

  cat > "$dir/seed/network-config" <<EOF
version: 2
ethernets:
  mgmt0:
    match: {macaddress: "52:54:00:00:00:$hex"}
    set-name: mgmt0
    dhcp4: true
  lab0:
    match: {macaddress: "52:54:00:10:00:$hex"}
    set-name: lab0
    addresses: [10.99.0.$id/24]
EOF

  hdiutil makehybrid -quiet -iso -joliet -default-volume-name cidata \
    -o "$dir/seed.iso" "$dir/seed"
  echo "สร้าง $name แล้ว (SSH port $((22200 + id)), $net, IP ทดสอบ 10.99.0.$id)"
}

cmd_start() {
  local name="$1" capture="${2:-}"
  local dir; dir="$(vm_dir "$name")"
  [[ -f "$dir/vm.conf" ]] || { echo "ไม่พบ VM $name" >&2; exit 1; }
  if [[ -f "$dir/qemu.pid" ]] && kill -0 "$(cat "$dir/qemu.pid")" 2>/dev/null; then
    echo "$name รันอยู่แล้ว"; return
  fi
  cmd_net_up >/dev/null
  local dump=()
  if [[ "$capture" == "capture" ]]; then
    mkdir -p "$LAB_DIR/captures"
    local pcap; pcap="$LAB_DIR/captures/$name-$(date +%Y%m%d-%H%M%S).pcap"
    dump=(-object "filter-dump,id=dump0,netdev=lab,file=$pcap")
    echo "capture → $pcap"
  fi
  qemu-system-aarch64 \
    -name "$name" \
    -machine virt -accel hvf -cpu host -smp 1 -m "$(conf "$name" ram)" \
    -drive "if=pflash,format=raw,readonly=on,file=$QEMU_SHARE/edk2-aarch64-code.fd" \
    -drive "if=pflash,format=raw,file=$dir/efi-vars.fd" \
    -drive "if=virtio,format=qcow2,file=$dir/disk.qcow2" \
    -drive "if=virtio,format=raw,readonly=on,file=$dir/seed.iso" \
    -netdev "user,id=mgmt,hostfwd=tcp:127.0.0.1:$(conf "$name" ssh_port)-:22" \
    -device "virtio-net-pci,netdev=mgmt,mac=$(conf "$name" mac_mgmt)" \
    -netdev "vde,id=lab,sock=$(net_sock "$(conf "$name" net)")" \
    -device "virtio-net-pci,netdev=lab,mac=$(conf "$name" mac_lab)" \
    ${dump[@]+"${dump[@]}"} \
    -display none -serial "file:$dir/serial.log" \
    -daemonize -pidfile "$dir/qemu.pid"
  echo "บูต $name แล้ว (pid $(cat "$dir/qemu.pid"))"
}

cmd_stop() {
  local dir; dir="$(vm_dir "$1")"
  if [[ -f "$dir/qemu.pid" ]] && kill -0 "$(cat "$dir/qemu.pid")" 2>/dev/null; then
    kill "$(cat "$dir/qemu.pid")" && rm -f "$dir/qemu.pid" && echo "ปิด $1 แล้ว"
  else
    echo "$1 ไม่ได้รันอยู่"
  fi
}

cmd_ssh() {
  local name="$1"; shift
  ssh -i "$SSH_KEY" -p "$(conf "$name" ssh_port)" \
    -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
    lab@127.0.0.1 "$@"
}

cmd_list() {
  printf '%-12s %-4s %-5s %-6s %-8s %s\n' NAME ID NET RAM SSH STATUS
  for conf_file in "$LAB_DIR"/vms/*/vm.conf; do
    [[ -f "$conf_file" ]] || continue
    local name; name="$(basename "$(dirname "$conf_file")")"
    local st=stopped pidf; pidf="$(dirname "$conf_file")/qemu.pid"
    [[ -f "$pidf" ]] && kill -0 "$(cat "$pidf")" 2>/dev/null && st="running"
    printf '%-12s %-4s %-5s %-6s %-8s %s\n' "$name" "$(conf "$name" id)" "$(conf "$name" net)" \
      "$(conf "$name" ram)" "$(conf "$name" ssh_port)" "$st"
  done
}

case "${1:-}" in
  create) shift; cmd_create "$@" ;;
  start)  shift; cmd_start "$@" ;;
  stop)   shift; cmd_stop "$@" ;;
  ssh)    shift; cmd_ssh "$@" ;;
  list)   cmd_list ;;
  net-up)   cmd_net_up ;;
  net-down) cmd_net_down ;;
  *) sed -n '2,10p' "$0"; sed -n '18p' "$0"; exit 1 ;;
esac
