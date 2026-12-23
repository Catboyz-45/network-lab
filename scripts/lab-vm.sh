#!/usr/bin/env bash
# จัดการ VM ของ lab ด้วย QEMU บน Mac Apple Silicon (แทน VirtualBox/UTM)
#
#   lab-vm.sh create  <name> <id> [lan|dmz] [ram_mb] [ubuntu|alpine]   สร้าง VM แบบ linked clone
#   lab-vm.sh start   <name> [capture]   บูต VM (capture = เขียน pcap ของ NIC lab ใบแรก)
#   lab-vm.sh stop    <name>             สั่ง poweroff ใน VM (ไม่ตอบใน 60 วินาทีค่อยปิดแบบดึงปลั๊ก)
#   lab-vm.sh ssh     <name> [command]   SSH เข้า VM
#   lab-vm.sh wait    <name>             รอจน SSH ได้และติดตั้งแพ็กเกจครั้งแรกเสร็จ
#   lab-vm.sh push    <name>             ส่ง configs/<name>/etc เข้า /etc ของ VM (มีผลหลัง restart VM)
#   lab-vm.sh compact <name>             ล้างไฟล์ขยะ + fstrim ใน VM แล้วบีบไฟล์ดิสก์ (VM จะถูกปิด)
#   lab-vm.sh delete  <name>             ลบ VM (ต้องปิดก่อน)
#   lab-vm.sh list                       ดู VM ทั้งหมดและสถานะ
#   lab-vm.sh net-up | net-down          เปิด/ปิด switch lab-lan และ lab-dmz เอง
#
# <id> คือเลข 1-99 ใช้กำหนด port SSH (22200+id), MAC และ IP ทดสอบ (10.99.0.<id>)
# ubuntu = server (Ubuntu 24.04), alpine = client เบา ๆ (Alpine 3.25)
#
# Network ของแต่ละ VM:
#   NIC 1 : user-mode NAT ของ QEMU ออกเน็ตได้ (โหลดแพ็กเกจ) + SSH จาก Mac ผ่าน 127.0.0.1:222xx
#           ชื่อใน VM: ubuntu = mgmt0, alpine = eth0
#   NIC 2 : เครือข่ายจำลองระหว่าง VM (lab-lan หรือ lab-dmz) ผ่าน vde_switch
#           ชื่อใน VM: ubuntu = lab0, alpine = eth1
#           เชื่อมกันด้วย Unix socket ในเครื่องเท่านั้น ไม่มี IP/port ออกไปเครือข่ายจริง
#           (เทียบ Internal Network ของ VirtualBox) switch จะถูกเปิดให้เองตอน start VM
#   ถ้าเครื่องอยู่ใน scripts/cables.txt จะใช้สายแลนจุดต่อจุดตามไฟล์นั้นแทน vde_switch
#   (มี NIC lab ได้หลายใบ: port 1 = eth1/lab0, port 2 = eth2, ...)
set -euo pipefail

LAB_DIR="${LAB_DIR:-$HOME/lab}"
SSH_KEY="${SSH_KEY:-$HOME/.ssh/lab_ed25519}"
QEMU_SHARE="$(brew --prefix qemu)/share/qemu"
DISK_SIZE="15G"
CABLES="${CABLES:-$(cd "$(dirname "$0")" && pwd)/cables.txt}"

base_img() {
  case "$1" in
    ubuntu) echo "$LAB_DIR/iso/noble-server-cloudimg-arm64.img" ;;
    alpine) echo "$LAB_DIR/iso/alpine-3.25.0-aarch64-cloudinit-r0.qcow2" ;;
    *) echo "unknown os: $1" >&2; exit 1 ;;
  esac
}

NETS="lan dmz"
NET_DIR="$LAB_DIR/net"

# lab-lan / lab-dmz: switch แยกกัน = คนละ L2 segment
net_sock() {
  case "$1" in
    lan|dmz) echo "$NET_DIR/$1.ctl" ;;
    *) echo "unknown network: $1" >&2; exit 1 ;;
  esac
}

# pidfile เชื่อไม่ได้เสมอ (เช่นหลัง restart เครื่อง เลข pid อาจเป็นของโปรแกรมอื่นไปแล้ว)
# จึงเช็กด้วยว่า process นั้นเป็นโปรแกรมที่เราคาดไว้จริง ก่อนจะถือว่ารันอยู่หรือสั่ง kill
pid_is() {
  local pidfile="$1" pattern="$2" pid
  [[ -f "$pidfile" ]] || return 1
  pid="$(cat "$pidfile")"
  ps -p "$pid" -o command= 2>/dev/null | grep -qF -- "$pattern"
}

net_running() { pid_is "$NET_DIR/$1.pid" "vde_switch -s $NET_DIR/$1.ctl"; }

cmd_net_up() {
  mkdir -p "$NET_DIR"
  for n in $NETS; do
    if net_running "$n"; then continue; fi
    rm -rf "$NET_DIR/$n.pid" "$NET_DIR/$n.ctl" "$NET_DIR/$n.mgmt"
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

# สายของเครื่องหนึ่ง เรียงตาม port: "<port> <ชื่อไฟล์ socket> <on|off>"
# เครื่องฝั่งซ้ายของบรรทัดเป็น server ของ socket (on) ฝั่งขวาเป็น client (off)
cables_of() {
  [[ -f "$CABLES" ]] || return 0
  sed 's/#.*//' "$CABLES" | awk -v vm="$1" '
    NF == 0 { next }
    NF != 2 || $1 !~ /^[^:]+:[1-9]$/ || $2 !~ /^[^:]+:[1-9]$/ {
      print "cables.txt อ่านไม่ได้: " $0 > "/dev/stderr"; bad = 1; exit }
    { if (seen[$1]++ || seen[$2]++) {
        print "cables.txt: port ถูกเสียบซ้ำ: " $0 > "/dev/stderr"; bad = 1; exit }
      split($1, a, ":"); split($2, b, ":")
      sock = a[1] "." a[2]
      if (a[1] == vm) print a[2], sock, "on"
      if (b[1] == vm) print b[2], sock, "off" }
    END { exit bad }' | sort -n
}

vm_dir() { echo "$LAB_DIR/vms/$1"; }
# อ่านค่าจาก vm.conf (ถ้าไม่มี key ใช้ค่า default ที่ส่งมาเป็นตัวที่ 3)
conf() { grep "^$2=" "$(vm_dir "$1")/vm.conf" | cut -d= -f2 || echo "${3:-}"; }
vm_running() { pid_is "$(vm_dir "$1")/qemu.pid" "qemu-system-aarch64 -name $1 "; }

cmd_create() {
  local name="$1" id="$2" net="${3:-lan}" ram="${4:-1024}" os="${5:-ubuntu}"
  local dir base; dir="$(vm_dir "$name")"; base="$(base_img "$os")"
  [[ "$id" =~ ^[1-9][0-9]?$ ]] || { echo "id ต้องเป็นเลข 1-99" >&2; exit 1; }
  if grep -qx "id=$id" "$LAB_DIR"/vms/*/vm.conf 2>/dev/null; then
    echo "id $id ถูกใช้แล้ว (SSH port, MAC และ IP จะชนกัน)" >&2; exit 1
  fi
  [[ -e "$dir" ]] && { echo "$name มีอยู่แล้ว" >&2; exit 1; }
  [[ -f "$base" ]] || { echo "ไม่พบ $base" >&2; exit 1; }
  [[ -f "$SSH_KEY.pub" ]] || { echo "ไม่พบ $SSH_KEY.pub" >&2; exit 1; }
  net_sock "$net" >/dev/null
  # ถ้าขั้นไหนล้ม ลบโฟลเดอร์ที่สร้างค้างไว้ ไม่งั้น create/delete รอบหน้าจะใช้ไม่ได้
  trap 'rm -rf "$dir"' ERR
  mkdir -p "$dir/seed"
  local hex; hex=$(printf '%02x' "$id")

  # linked clone: เขียนเฉพาะส่วนต่างลง disk.qcow2 ส่วนที่เหลืออ่านจาก image ต้นแบบ
  qemu-img create -q -f qcow2 -b "$base" -F qcow2 "$dir/disk.qcow2" "$DISK_SIZE"
  cp "$QEMU_SHARE/edk2-aarch64-vars.fd" "$dir/efi-vars.fd"

  cat > "$dir/vm.conf" <<EOF
id=$id
os=$os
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

  local shell=/bin/bash packages="net-tools, tcpdump, nmap, dnsutils, curl, traceroute"
  local pw="    lock_passwd: true"
  if [[ "$os" == "alpine" ]]; then
    shell=/bin/ash packages="sudo, tcpdump, nmap, bind-tools, curl, iputils"
    # sshd ของ Alpine ไม่ใช้ PAM จึงไม่ยอมให้ user ที่ password ถูก lock (!) login แม้ใช้ key
    # ตั้งเป็น "*" แทน = ไม่มีรหัสผ่านที่ใช้ได้ แต่ไม่นับว่าถูก lock
    pw=$'    lock_passwd: false\n    hashed_passwd: "*"'
  fi
  cat > "$dir/seed/user-data" <<EOF
#cloud-config
hostname: $name
users:
  - name: lab
    shell: $shell
    sudo: ALL=(ALL) NOPASSWD:ALL
$pw
    ssh_authorized_keys:
      - $(cat "$SSH_KEY.pub")
ssh_pwauth: false
package_update: true
packages: [$packages]
EOF

  if [[ "$os" == "alpine" ]]; then
    # Alpine ไม่เปลี่ยนชื่อ NIC: NIC แรก = eth0 (mgmt), NIC สอง = eth1 (lab)
    cat > "$dir/seed/network-config" <<EOF
version: 2
ethernets:
  eth0:
    dhcp4: true
  eth1:
    addresses: [10.99.0.$id/24]
EOF
  else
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
  fi

  hdiutil makehybrid -quiet -iso -joliet -default-volume-name cidata \
    -o "$dir/seed.iso" "$dir/seed"
  trap - ERR
  echo "สร้าง $name แล้ว ($os, SSH port $((22200 + id)), lab-$net, IP ทดสอบ 10.99.0.$id)"
}

cmd_start() {
  local name="$1" capture="${2:-}"
  local dir; dir="$(vm_dir "$name")"
  [[ -f "$dir/vm.conf" ]] || { echo "ไม่พบ VM $name" >&2; exit 1; }
  if vm_running "$name"; then echo "$name รันอยู่แล้ว"; return; fi
  rm -f "$dir/qemu.pid"
  cmd_net_up >/dev/null
  # NIC ฝั่ง lab: ตามสายใน cables.txt ถ้าไม่มีสายใช้ vde_switch
  local nics=() cables port sock server want=1 hex opt
  hex="$(printf '%02x' "$(conf "$name" id)")"
  cables="$(cables_of "$name")"
  if [[ -n "$cables" ]]; then
    mkdir -p "$NET_DIR/cable"
    while read -r port sock server; do
      [[ "$port" == "$want" ]] || { echo "cables.txt: $name ขาด port $want" >&2; exit 1; }
      # stream ไม่ทำ packet หาย (dgram บน macOS มี buffer 4KB packet ใหญ่จะหาย)
      # client ต่อใหม่เองทุก 1 วินาที จึง start/restart เครื่องไหนก่อนก็ได้
      opt=""; [[ "$server" == off ]] && opt=",reconnect-ms=1000"
      nics+=(-netdev "stream,id=lab$port,server=$server,addr.type=unix,addr.path=$NET_DIR/cable/$sock$opt"
             -device "virtio-net-pci,netdev=lab$port,mac=52:54:00:1$((port - 1)):00:$hex")
      want=$((want + 1))
    done <<< "$cables"
  else
    nics=(-netdev "vde,id=lab1,sock=$(net_sock "$(conf "$name" net)")"
          -device "virtio-net-pci,netdev=lab1,mac=$(conf "$name" mac_lab)")
  fi
  local dump=()
  if [[ "$capture" == "capture" ]]; then
    mkdir -p "$LAB_DIR/captures"
    local pcap; pcap="$LAB_DIR/captures/$name-$(date +%Y%m%d-%H%M%S).pcap"
    dump=(-object "filter-dump,id=dump0,netdev=lab1,file=$pcap")
    echo "capture → $pcap"
  fi
  # discard=unmap: เมื่อใน VM ลบไฟล์แล้วสั่ง fstrim พื้นที่จะถูกคืนในไฟล์ disk.qcow2 ด้วย
  qemu-system-aarch64 \
    -name "$name" \
    -machine virt -accel hvf -cpu host -smp 1 -m "$(conf "$name" ram)" \
    -drive "if=pflash,format=raw,readonly=on,file=$QEMU_SHARE/edk2-aarch64-code.fd" \
    -drive "if=pflash,format=raw,file=$dir/efi-vars.fd" \
    -drive "if=virtio,format=qcow2,discard=unmap,detect-zeroes=unmap,file=$dir/disk.qcow2" \
    -drive "if=virtio,format=raw,readonly=on,file=$dir/seed.iso" \
    -netdev "user,id=mgmt,hostfwd=tcp:127.0.0.1:$(conf "$name" ssh_port)-:22" \
    -device "virtio-net-pci,netdev=mgmt,mac=$(conf "$name" mac_mgmt)" \
    "${nics[@]}" \
    ${dump[@]+"${dump[@]}"} \
    -display none -serial "file:$dir/serial.log" \
    -daemonize -pidfile "$dir/qemu.pid"
  echo "บูต $name แล้ว (pid $(cat "$dir/qemu.pid"))"
}

cmd_stop() {
  local name="$1" dir; dir="$(vm_dir "$name")"
  if ! vm_running "$name"; then rm -f "$dir/qemu.pid"; echo "$name ไม่ได้รันอยู่"; return; fi
  local pid; pid="$(cat "$dir/qemu.pid")"
  cmd_ssh "$name" -o ConnectTimeout=5 'sudo poweroff' >/dev/null 2>&1 || true
  for _ in $(seq 1 60); do
    vm_running "$name" || { rm -f "$dir/qemu.pid"; echo "ปิด $name แล้ว"; return; }
    sleep 1
  done
  # VM ไม่ตอบ poweroff: สั่งปิด QEMU แล้วรอให้ออกจริง (ไม่งั้นไฟล์ดิสก์ยังถูก lock อยู่)
  kill "$pid" 2>/dev/null || true
  for _ in $(seq 1 10); do vm_running "$name" || break; sleep 1; done
  if vm_running "$name"; then kill -9 "$pid" 2>/dev/null || true; sleep 1; fi
  rm -f "$dir/qemu.pid"
  echo "ปิด $name แล้ว (VM ไม่ตอบ poweroff จึงสั่งปิดจาก QEMU)"
}

cmd_ssh() {
  local name="$1"; shift
  ssh -i "$SSH_KEY" -p "$(conf "$name" ssh_port)" \
    -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
    lab@127.0.0.1 "$@"
}

cmd_push() {
  local name="$1" src; src="$(cd "$(dirname "$0")/.." && pwd)/configs/$1"
  [[ -d "$src/etc" ]] || { echo "ไม่พบ configs/$name/etc" >&2; exit 1; }
  # -o = ไฟล์ปลายทางเป็นของ root, netplan ต้องอ่านได้เฉพาะ root
  COPYFILE_DISABLE=1 tar --no-xattrs --format ustar -C "$src" -cf - $(cd "$src" && find etc -type f ! -name .DS_Store) |
    cmd_ssh "$name" 'sudo tar -C / -xof - && { [ ! -d /etc/netplan ] || sudo chmod 600 /etc/netplan/*.yaml; }'
  echo "ส่ง config เข้า $name แล้ว"
}

wait_ssh() {
  for _ in $(seq 1 60); do
    cmd_ssh "$1" -o ConnectTimeout=3 true 2>/dev/null && return 0
    sleep 3
  done
  echo "SSH เข้า $1 ไม่ได้" >&2; return 1
}

cmd_wait() {
  wait_ssh "$1"
  cmd_ssh "$1" 'cloud-init status --wait >/dev/null 2>&1 || true'
}

cmd_compact() {
  local name="$1" dir; dir="$(vm_dir "$name")"
  local os base disk before after
  os="$(conf "$name" os ubuntu)"; disk="$dir/disk.qcow2"
  # ต้องใช้ backing file ที่ดิสก์ผูกอยู่จริง ไม่ใช่ path ในสคริปต์
  # (ถ้าสองอย่างไม่ตรงกัน ดิสก์ใหม่จะเสียแบบเงียบ ๆ)
  base="$(qemu-img info -U --output=json "$disk" | python3 -I -c \
    'import json,sys; d=json.load(sys.stdin); print(d.get("full-backing-filename") or d.get("backing-filename") or "")')"
  [[ -n "$base" && -f "$base" ]] || { echo "หา backing file ของ $name ไม่เจอ ยกเลิก compact" >&2; exit 1; }
  before="$(du -h "$disk" | cut -f1)"
  vm_running "$name" || cmd_start "$name" >/dev/null
  wait_ssh "$name"
  # รอ cloud-init ลงแพ็กเกจให้เสร็จก่อน จะได้ไม่ poweroff ตัดกลางทาง
  cmd_ssh "$name" 'cloud-init status --wait >/dev/null 2>&1 || true'
  if [[ "$os" == "ubuntu" ]]; then
    cmd_ssh "$name" 'sudo apt-get clean; sudo journalctl --vacuum-size=50M >/dev/null 2>&1; sudo fstrim -av'
  else
    # fstrim ของ BusyBox ไม่มี -a ต้องระบุ mount point
    cmd_ssh "$name" 'sudo rm -rf /var/cache/apk/*; sudo fstrim -v /'
  fi
  cmd_stop "$name" >/dev/null
  # เขียนดิสก์ใหม่โดยเก็บเฉพาะส่วนที่ต่างจาก image ต้นแบบ (ส่วนที่ถูก trim แล้วไม่ถูกเขียน)
  vm_running "$name" && { echo "$name ยังไม่ปิด ยกเลิก compact" >&2; exit 1; }
  trap 'rm -f "$disk.new"' ERR
  qemu-img convert -O qcow2 -B "$base" -F qcow2 "$disk" "$disk.new"
  qemu-img check -q "$disk.new"
  mv "$disk.new" "$disk"
  trap - ERR
  after="$(du -h "$disk" | cut -f1)"
  echo "บีบ $name แล้ว: $before → $after"
}

cmd_delete() {
  local name="$1" dir; dir="$(vm_dir "$name")"
  [[ -f "$dir/vm.conf" ]] || { echo "ไม่พบ VM $name" >&2; exit 1; }
  vm_running "$name" && { echo "$name ยังรันอยู่ สั่ง stop ก่อน" >&2; exit 1; }
  rm -rf "$dir" && echo "ลบ $name แล้ว"
}

cmd_list() {
  printf '%-12s %-4s %-7s %-5s %-6s %-6s %-7s %s\n' NAME ID OS NET RAM SSH DISK STATUS
  for conf_file in "$LAB_DIR"/vms/*/vm.conf; do
    [[ -f "$conf_file" ]] || continue
    local name st=stopped; name="$(basename "$(dirname "$conf_file")")"
    vm_running "$name" && st="running"
    local net; net="$(conf "$name" net)"
    [[ -n "$(cables_of "$name")" ]] && net=cable
    printf '%-12s %-4s %-7s %-5s %-6s %-6s %-7s %s\n' "$name" "$(conf "$name" id)" \
      "$(conf "$name" os ubuntu)" "$net" "$(conf "$name" ram)" \
      "$(conf "$name" ssh_port)" "$(du -h "$(vm_dir "$name")/disk.qcow2" | cut -f1)" "$st"
  done
}

case "${1:-}" in
  create)   shift; cmd_create "$@" ;;
  start)    shift; cmd_start "$@" ;;
  stop)     shift; cmd_stop "$@" ;;
  ssh)      shift; cmd_ssh "$@" ;;
  wait)     shift; cmd_wait "$@" ;;
  push)     shift; cmd_push "$@" ;;
  compact)  shift; cmd_compact "$@" ;;
  delete)   shift; cmd_delete "$@" ;;
  list)     cmd_list ;;
  net-up)   cmd_net_up ;;
  net-down) cmd_net_down ;;
  *) sed -n '2,16p' "$0"; exit 1 ;;
esac
