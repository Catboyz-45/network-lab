# Day 03: Switching, VLAN, Trunk

วันที่: 2026-12-23

## เป้าหมาย

สร้าง VLAN 10/20/30 และพิสูจน์ว่าข้าม VLAN ไม่ได้

**ผลงาน:** [configs/hq-sw01](../../configs/hq-sw01/etc/local.d/switch.start) · [configs/hq-sw02](../../configs/hq-sw02/etc/local.d/switch.start) · [สายใน lab](../../scripts/cables.txt)

## สิ่งที่ทำ

- สร้างสวิตช์ 2 ตัว (`hq-sw01`, `hq-sw02`) จาก Alpine Linux ใช้ Linux bridge แบบแยก VLAN
- เพิ่มเครื่อง Guest (`hq-gst01`)
- ให้ `lab-vm.sh` ต่อสายแลนจุดต่อจุดตาม `scripts/cables.txt` เพราะ `vde_switch` เดิมเอาทุกเครื่องมาอยู่วงเดียวกันหมด
- ย้าย VM จาก IP ทดสอบ `10.99.0.x` มาใช้ IP ตาม [IP plan](../ip-plan.md)
- ทดสอบ ping และจับ packet บน trunk

## ผังการต่อสาย

```text
        hq-sw01                          hq-sw02
   ┌───────────────┐      trunk     ┌───────────────┐
   │          eth1 ├────────────────┤ eth1          │
   │ eth2     eth3 │ VLAN 10,20,    │ eth2     eth3 │
   └──┬─────────┬──┘ 30,99 (tagged) └──┬─────────┬──┘
   VLAN 10   VLAN 20                VLAN 10   VLAN 30
   hq-pc01   hq-dns01               hq-pc02   hq-gst01
   Office    Server                 Office    Guest
   .0.11/24  .1.130/27              .0.12/24  .1.5/25
```

IP ของ pc01, pc02 และ gst01 ตั้งมือชั่วคราว วันที่ 6 จะเปลี่ยนไปรับจาก DHCP

## พื้นฐานที่ต้องเข้าใจ

| คำ | ความหมายง่าย ๆ |
|---|---|
| Switch | กล่องต่อสายแลน จำว่าเครื่องไหน (MAC) อยู่ port ไหน แล้วส่งไปให้ถูก port |
| VLAN | แบ่งสวิตช์ตัวเดียวให้เหมือนมีหลายตัวแยกกัน ต่าง VLAN = เหมือนไม่ได้เสียบสายถึงกัน |
| Access port | port ของเครื่องลูก อยู่ VLAN เดียว เครื่องลูกไม่รู้ด้วยซ้ำว่ามี VLAN |
| Trunk port | port ระหว่างสวิตช์ สายเส้นเดียวขนได้หลาย VLAN |
| Tag (802.1Q) | ป้าย 4 byte ที่ติดบน frame ตอนวิ่งบน trunk บอกว่าเป็นของ VLAN ไหน |

**เปรียบเทียบ:** subnet คือเลขที่บ้าน ใครจะเขียนเลขอะไรติดหน้าบ้านตัวเองก็ได้ ส่วน VLAN คือกำแพงหมู่บ้าน ผู้ดูแลสวิตช์เป็นคนกำหนดจาก port ที่เสียบ เครื่องลูกเปลี่ยนเองไม่ได้

## Config หลักของสวิตช์ (hq-sw01)

```sh
ip link add br0 type bridge vlan_filtering 1 vlan_default_pvid 0 stp_state 0
trunk  eth1 10 20 30 99   # ไป hq-sw02
access eth2 10            # hq-pc01 (Office)
access eth3 20            # hq-dns01 (Server)
```

ตารางที่ได้จาก `sudo bridge vlan show`:

```text
port              vlan-id
eth1              10
                  20
                  30
                  99
eth2              10 PVID Egress Untagged
eth3              20 PVID Egress Untagged
br0               99
```

- `PVID` = frame ที่เข้ามาโดยไม่มี tag ให้ถือว่าเป็น VLAN นี้
- `Egress Untagged` = แกะ tag ออกก่อนส่งให้เครื่องลูก
- eth1 ไม่มี PVID แปลว่า frame ที่ไม่มี tag เข้ามาทาง trunk จะถูกทิ้ง

เทียบกับสวิตช์ Cisco (ไว้คุยกับพี่เลี้ยง ไม่ได้รันใน lab นี้):

```text
interface g0/2
 switchport mode access
 switchport access vlan 10
interface g0/1
 switchport mode trunk
 switchport trunk allowed vlan 10,20,30,99
```

## ผลทดสอบ

| # | ทดสอบ | คาดหวัง | ผลจริง | ผ่าน |
|---|---|---|---|---|
| 1 | pc01 → pc02 (VLAN 10 คนละสวิตช์) | ได้ | 3/3, 0% loss | ✅ |
| 2 | sw01 → sw02 (VLAN 99) | ได้ | 3/3, 0% loss | ✅ |
| 3 | pc01 → dns01 และ gst01 → dns01 (คนละ subnet) | ไม่ได้ | Host is unreachable | ✅ |
| 4 | gst01 ปลอม IP เป็น Office `192.168.0.13/24` → pc01 | ไม่ได้ | 0/3, 100% loss | ✅ |
| 5 | gst01 ปลอม IP เป็น Server `192.168.1.140/27` → dns01 | ไม่ได้ | 0/3, 100% loss | ✅ |
| 6 | เหมือนข้อ 4 แต่ย้าย port ของ gst01 ไป VLAN 10 | ได้ | 3/3, 0% loss | ✅ |
| 7 | เหมือนข้อ 5 แต่ย้าย port ของ gst01 ไป VLAN 20 | ได้ | 3/3, 0% loss | ✅ |
| 8 | ย้าย port กลับ VLAN 30 → dns01 | ไม่ได้ | 0/3, 100% loss | ✅ |

รันซ้ำทั้งชุดได้ด้วย `scripts/test-vlan.sh` (ประมาณ 20 วินาที คืนค่าให้เองเมื่อจบ)

**ข้อไหนพิสูจน์ VLAN:** ข้อ 3 ยังไม่พอ เพราะไม่ได้ตั้งแต่วันที่ 2 ที่ยังไม่มี VLAN แล้ว (ไม่มีเส้นทางข้าม subnet) ข้อ 4 กับ 5 ตัดเรื่อง subnet ออกไป IP อยู่ subnet เดียวกันแล้วก็ยังไปไม่ถึง และข้อ 6 กับ 7 เปลี่ยนแค่ VLAN ของ port อย่างเดียวก็ไปถึงทันที (แปลว่าปลายทางไม่ได้เสีย) จึงสรุปได้ว่าตัวที่กั้นคือ VLAN

**ขอบเขต:** ผลนี้ใช้กับขา lab เท่านั้น VM ทุกตัวยังมีขา management (NAT ของ QEMU) ไว้โหลดแพ็กเกจและให้ Mac SSH เข้า จาก gst01 ยังต่อไปถึงช่อง SSH ของ dns01 ผ่าน Mac (`10.0.2.2:22210`) ได้ แม้ login ไม่ได้ถ้าไม่มี key ขานี้มีเฉพาะใน lab บริษัทจริงไม่มี

### Packet บน trunk

จับที่ `eth1` ของ hq-sw01 ขณะรัน `test-vlan.sh` (ตัดมาบางบรรทัด) สายเส้นเดียวเห็นหลาย VLAN:

```text
vlan 10, IPv4, 192.168.0.11 > 192.168.0.12: ICMP echo request
vlan 10, IPv4, 192.168.0.12 > 192.168.0.11: ICMP echo reply
vlan 99, IPv4, 192.168.1.162 > 192.168.1.164: ICMP echo request
vlan 30, ARP, Request who-has 192.168.1.130 tell 192.168.1.140
```

บรรทัดสุดท้ายคือ gst01 ที่ปลอม IP กำลังตะโกนหา dns01 เสียงข้าม trunk มาถึง hq-sw01 แล้ว แต่ sw01 ไม่ส่งต่อให้ dns01 เพราะ port นั้นเป็น VLAN 20 จึงไม่มีใครตอบ

ส่วนที่ `eth2` (port ของ pc01) packet เดียวกันไม่มี tag เลย เพราะสวิตช์แกะออกก่อนส่ง

ไฟล์อยู่ที่ `~/lab/captures/` (`day03-trunk.pcap` และ `day03-access.pcap`) เปิดใน Wireshark แล้วใช้ filter `vlan.id == 10`

## วิธีทำซ้ำ

```bash
# ครั้งแรกเท่านั้น: สร้างเครื่อง
scripts/lab-vm.sh create hq-sw01 1 lan 256 alpine
scripts/lab-vm.sh create hq-sw02 2 lan 256 alpine
scripts/lab-vm.sh create hq-gst01 13 lan 256 alpine

# เปิดทุกเครื่อง แล้วรอจนพร้อม
for vm in hq-sw01 hq-sw02 hq-pc01 hq-pc02 hq-dns01 hq-gst01; do scripts/lab-vm.sh start $vm; done
for vm in hq-sw01 hq-sw02 hq-pc01 hq-pc02 hq-dns01 hq-gst01; do scripts/lab-vm.sh wait $vm; done

# ลงเครื่องมือบนสวิตช์
for vm in hq-sw01 hq-sw02; do
  scripts/lab-vm.sh ssh $vm 'sudo apk add iproute2 && sudo rc-update add local default'
done

# ส่ง config แล้ว restart
for vm in hq-sw01 hq-sw02 hq-pc01 hq-pc02 hq-dns01 hq-gst01; do
  scripts/lab-vm.sh push $vm; scripts/lab-vm.sh stop $vm; scripts/lab-vm.sh start $vm
done
for vm in hq-sw01 hq-sw02 hq-pc01 hq-pc02 hq-dns01 hq-gst01; do scripts/lab-vm.sh wait $vm; done

# ดูตาราง VLAN และทดสอบ
scripts/lab-vm.sh ssh hq-sw01 'sudo bridge vlan show'
scripts/test-vlan.sh

# จับ packet บน trunk 30 วินาที (เปิดอีกหน้าต่างรัน test-vlan.sh ไปพร้อมกัน)
scripts/lab-vm.sh ssh hq-sw01 'sudo timeout 30 tcpdump -i eth1 -U -w -' > ~/lab/captures/day03-trunk.pcap
```

## คำถามทบทวน

1. VLAN ต่างจาก subnet ยังไง
<details><summary>เฉลย</summary>

Subnet แบ่งที่เลข IP (Layer 3) เครื่องลูกตั้งเองได้ ส่วน VLAN แบ่งที่สวิตช์ (Layer 2) เครื่องลูกเปลี่ยนเองไม่ได้ ปกติใช้คู่กัน 1 VLAN = 1 subnet
</details>

2. ทำไมต้องมี trunk ใช้ access port ต่อระหว่างสวิตช์ไม่ได้เหรอ
<details><summary>เฉลย</summary>

ได้ แต่ access port ขนได้ VLAN เดียว ถ้ามี 4 VLAN ต้องใช้สาย 4 เส้น trunk ใช้เส้นเดียวแล้วแยกด้วย tag
</details>

3. ถ้าคนใน Guest ตั้ง IP ตัวเองเป็นของ Server จะเข้า Server ได้ไหม
<details><summary>เฉลย</summary>

ไม่ได้ (ทดสอบข้อ 5) เพราะ port ที่เสียบยังเป็น VLAN 30
</details>

4. แล้ว Office กับ Server จะคุยกันยังไง
<details><summary>เฉลย</summary>

ต้องผ่าน router ที่มีขาอยู่ทั้งสอง VLAN ซึ่งเป็นงานวันที่ 4
</details>

## ปัญหาที่เจอ

- `vde_switch` ที่ใช้มาตั้งแต่วันแรกต่อทุกเครื่องเข้าวงเดียวกัน เปลี่ยนเป็นสายจุดต่อจุด (QEMU `stream` ผ่าน Unix socket) แล้วให้ VM เป็นสวิตช์แทน
- ตอนแรกใช้สายแบบ `dgram` แล้ว ping ขนาด 4400 byte ขึ้นไปหาย 100% (คาดว่าเพราะ buffer ของ macOS มีแค่ 4KB) เปลี่ยนเป็น `stream` แล้ว ping 40,000 byte ไม่หาย และส่ง TCP 50 MB ได้โดยไม่มีส่งซ้ำ
- ตอนแรกสวิตช์ไม่มี route กัน IP ของ lab จึงอาจหลุดออกขา management ไปเครือข่ายจริงได้ เพิ่ม route `unreachable 192.168.0.0/22` ให้ครบทุกเครื่องแล้ว
- สายจำลองไม่มีสัญญาณ link ถ้าอีกฝั่งปิดเครื่อง port จะยังขึ้นว่า UP ต้องดูจาก ping แทน
- สวิตช์ปิด STP ไว้ เพราะตอนนี้ไม่มีวงวนของสาย ถ้าวันหลังต่อสายสำรองระหว่างสวิตช์ต้องเปิด ไม่งั้น broadcast จะวนไม่หยุด

## Feedback จากพี่เลี้ยง
