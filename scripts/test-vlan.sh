#!/usr/bin/env bash
# ทดสอบ VLAN วันที่ 3 ซ้ำได้ (ประมาณ 30 วินาที) ต้อง start hq-sw01, sw02, pc01, pc02, dns01, gst01 ไว้ก่อน
# ระหว่างทดสอบจะเพิ่ม IP ปลอมให้ hq-gst01 และย้าย port ของมันชั่วคราว จบแล้วคืนค่าให้เอง
set -uo pipefail
LAB="$(cd "$(dirname "$0")" && pwd)/lab-vm.sh"
OFFICE=192.168.0.13/24 SERVER=192.168.1.140/27   # IP ปลอมของ Guest
fail=0

vm() { local name="$1"; shift; "$LAB" ssh "$name" "$@"; }

# expect <ok|blocked> <คำอธิบาย> <จาก> <IP ปลายทาง>
expect() {
  local got out; out="$(vm "$3" "ping -c3 -W1 $4" 2>&1)"
  if grep -q ' 0% packet loss' <<< "$out"; then got=ok
  elif grep -qE '100% packet loss|unreachable' <<< "$out"; then got=blocked
  else got="error: $out"; fi
  if [[ "$got" == "$1" ]]; then echo "✅ $2: $got"; else echo "❌ $2: คาดว่า $1 ได้ $got"; fail=1; fi
}

guest_vlan() {
  vm hq-sw02 "for v in 10 20 30; do sudo bridge vlan del dev eth3 vid \$v 2>/dev/null; done
    sudo bridge vlan add dev eth3 vid $1 pvid untagged" || { echo "❌ ย้าย port ไม่ได้"; fail=1; }
}
restore() {
  guest_vlan 30
  vm hq-gst01 "sudo ip addr del $OFFICE dev eth1; sudo ip addr del $SERVER dev eth1" 2>/dev/null
}
trap restore EXIT

expect ok      "1 pc01 → pc02 (VLAN 10 คนละสวิตช์)" hq-pc01 192.168.0.12
expect ok      "2 sw01 → sw02 (VLAN 99)" hq-sw01 192.168.1.164
expect blocked "3 pc01 → dns01 (คนละ subnet)" hq-pc01 192.168.1.130
vm hq-gst01 "sudo ip addr add $OFFICE dev eth1; sudo ip addr add $SERVER dev eth1"
expect blocked "4 Guest ปลอม IP Office → pc01" hq-gst01 192.168.0.11
expect blocked "5 Guest ปลอม IP Server → dns01" hq-gst01 192.168.1.130
guest_vlan 10
expect ok      "6 เหมือนข้อ 4 แต่ย้าย port ไป VLAN 10" hq-gst01 192.168.0.11
guest_vlan 20
expect ok      "7 เหมือนข้อ 5 แต่ย้าย port ไป VLAN 20" hq-gst01 192.168.1.130
guest_vlan 30
expect blocked "8 ย้าย port กลับ VLAN 30 → dns01" hq-gst01 192.168.1.130
exit "$fail"
