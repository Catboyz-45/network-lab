# Network Lab: เครือข่ายบริษัทจำลอง 50 คน (HQ + สาขา)

งานฝึกงาน Network Workshop 15 วัน สร้างเครือข่ายจำลองทีละชั้น ตั้งแต่ subnet/VLAN จนถึง Firewall, VPN และ Monitoring
ทุกอย่างรันใน lab บนเครื่องตัวเอง ไม่แตะระบบจริงของบริษัท

## ภาพรวม

![network diagram](diagrams/network.png)

| ส่วน | รายละเอียด |
|---|---|
| HQ | แผนก Office, Server, Guest + DMZ (web server) |
| สาขา | 1 แผนก |
| บริการ | DHCP, DNS ภายใน, NAT ออกอินเทอร์เน็ต |
| ความปลอดภัย | Guest เข้า Server ไม่ได้, Firewall + DMZ แบบ least privilege |
| เชื่อม HQ–สาขา | Site-to-Site VPN (WireGuard / IPsec) |
| Monitoring | Zabbix / LibreNMS แจ้งเตือนเมื่อลิงก์ล่ม |

รายละเอียด: [IP plan](docs/ip-plan.md) · [เอกสารออกแบบ](docs/design.md) · [lab-notes](docs/lab-notes.md)

## สภาพแวดล้อม lab

- Host: MacBook Air M4 (ARM64), RAM 16GB
- Hypervisor: QEMU + HVF สั่งงานด้วย [scripts/lab-vm.sh](scripts/lab-vm.sh) (แทน VirtualBox/UTM เพื่อให้สร้าง VM ด้วยสคริปต์ได้)
- VM: Ubuntu Server 24.04 ARM64 (server) และ Alpine 3.25 aarch64 (client เบา ๆ) จาก cloud image + cloud-init ใช้ linked clone (qcow2 overlay)
- จำลองอุปกรณ์: Cisco Packet Tracer / GNS3
- Firewall: _(ระบุ เช่น Ubuntu + nftables แทน pfSense เพราะ pfSense ไม่มีรุ่น ARM)_
- Network ของแต่ละ VM (**ไม่ใช้ Bridged**):
  - NIC 1 (`mgmt0` บน Ubuntu, `eth0` บน Alpine): NAT ของ QEMU ไว้โหลดแพ็กเกจ + SSH จาก Mac ที่ `127.0.0.1:222<id>`
  - NIC 2 (`lab0` บน Ubuntu, `eth1` บน Alpine): ต่อเข้า `vde_switch` ของ `lab-lan` หรือ `lab-dmz` ผ่าน Unix socket ในเครื่อง (เทียบ Internal Network)
  - เครื่องที่อยู่ใน [scripts/cables.txt](scripts/cables.txt) จะต่อสายจุดต่อจุดตามไฟล์นั้นแทน และมี NIC lab ได้หลายใบ
- ไฟล์ใหญ่ (image, ดิสก์ VM, pcap) อยู่ที่ `~/lab/` นอก repo

### ใช้งาน lab

```bash
scripts/lab-vm.sh create hq-dns01 10 lan               # สร้าง Ubuntu (id 10 → SSH port 22210, IP ทดสอบ 10.99.0.10)
scripts/lab-vm.sh create hq-pc01 11 lan 256 alpine     # สร้าง client Alpine RAM 256MB
scripts/lab-vm.sh start hq-dns01 [capture]             # บูต (capture = เขียน pcap ของ NIC lab ไปที่ ~/lab/captures)
scripts/lab-vm.sh ssh hq-dns01                         # SSH เข้า VM (key: ~/.ssh/lab_ed25519)
scripts/lab-vm.sh list                                 # ดูสถานะและขนาดดิสก์
scripts/lab-vm.sh stop hq-dns01                        # สั่ง poweroff ใน VM
scripts/lab-vm.sh wait hq-sw01                         # รอจน SSH ได้และพร้อมใช้
scripts/test-vlan.sh                                   # ทดสอบ VLAN ทั้งชุด
scripts/lab-vm.sh push hq-sw01                         # ส่ง configs/hq-sw01/etc เข้า VM (มีผลหลัง restart VM)
scripts/lab-vm.sh compact hq-dns01                     # ล้างขยะ + บีบไฟล์ดิสก์ (VM จะถูกปิด)
scripts/lab-vm.sh delete hq-pc01                       # ลบ VM (ต้องปิดก่อน)
```

ดิสก์ของ VM โตขึ้นเรื่อย ๆ จากการอัปเดตใน VM ถ้าพื้นที่ Mac เหลือน้อยให้สั่ง `compact` ทีละเครื่อง
(ครั้งแรกลด hq-dns01 จาก 3.5GB เหลือ 562MB)

## อุปกรณ์

| ชื่อ | หน้าที่ | IP (management) | config |
|---|---|---|---|
| hq-rtr01 | Router HQ / inter-VLAN | | [configs/hq-rtr01](configs/hq-rtr01) |
| hq-sw01 | Switch HQ (VLAN 10/20/30) | 192.168.1.162 | [configs/hq-sw01](configs/hq-sw01) |
| hq-sw02 | Switch HQ ตัวที่ 2 ต่อ trunk กับ hq-sw01 | 192.168.1.164 | [configs/hq-sw02](configs/hq-sw02) |
| hq-fw01 | Firewall + DMZ | | [configs/hq-fw01](configs/hq-fw01) |
| hq-dns01 | DHCP + DNS ภายใน | | [configs/hq-dns01](configs/hq-dns01) |
| hq-web01 | Web server ใน DMZ | | [configs/hq-web01](configs/hq-web01) |
| hq-mon01 | Zabbix / LibreNMS | | [configs/hq-mon01](configs/hq-mon01) |
| br-rtr01 | Router สาขา + VPN | | [configs/br-rtr01](configs/br-rtr01) |

ตั้งชื่อเครื่องตามรูปแบบ `hq-xxx01` / `br-xxx01` เมื่อเพิ่มเครื่องให้สร้างโฟลเดอร์ใน `configs/` ชื่อเดียวกัน

## ความคืบหน้า

| วัน | หัวข้อ | สถานะ | รายงาน |
|---|---|---|---|
| 0 | Setup lab | 🟨 | [day00](docs/daily/day00.md) |
| 1 | OSI/TCP-IP + Wireshark | ✅ | [day01](docs/daily/day01.md) |
| 2 | IP Addressing / Subnetting | ✅ | [day02](docs/daily/day02.md) |
| 3 | Switching, VLAN, Trunk | ✅ | [day03](docs/daily/day03.md) |
| 4 | Inter-VLAN Routing | ⬜ | |
| 5 | Static Routing + ทบทวน | ⬜ | |
| 6 | DHCP + DNS | ⬜ | |
| 7 | NAT/PAT + ACL | ⬜ | |
| 8 | OSPF | ⬜ | |
| 9 | Firewall + DMZ | ⬜ | |
| 10 | Linux network tools | ⬜ | |
| 11 | Monitoring (SNMP) | ⬜ | |
| 12 | Site-to-Site VPN | ⬜ | |
| 13 | Troubleshooting Challenge | ⬜ | |
| 14 | Hardening + เอกสาร | ⬜ | |
| 15 | Presentation + Demo | ⬜ | |

สถานะ: ⬜ ยังไม่เริ่ม · 🟨 กำลังทำ · ✅ เสร็จ

## โครงสร้าง repo

```text
docs/           IP plan, เอกสารออกแบบ, lab-notes, รายงานรายวัน (docs/daily/)
diagrams/       ไฟล์ .drawio + .png ที่ export แล้ว
configs/        config ของแต่ละอุปกรณ์ แยกโฟลเดอร์ตามชื่อเครื่อง
gns3/           ไฟล์โปรเจกต์ .gns3 (ไม่รวม image)
packet-tracer/  ไฟล์ .pkt
scripts/        สคริปต์ติดตั้งและทดสอบ
secrets/        ความลับจริง (ถูก ignore เก็บเฉพาะ *.example)
captures/       ไฟล์ .pcap (ถูก ignore ใส่ภาพ capture ในรายงานแทน)
```

## กติกา

- ห้าม commit ISO, ดิสก์ VM, snapshot (มีใน `.gitignore` แล้ว)
- ห้าม commit private key, รหัสผ่าน, SNMP community: ใน config ให้แทนด้วย `<REDACTED>` แล้วเก็บค่าจริงใน `secrets/`
- ห้ามใช้ password จริงของบริษัทใน lab และห้าม nmap นอก lab
- ทุกเย็น: snapshot VM แล้ว commit งานของวัน เช่น `day03: VLAN 10/20/30 + trunk`
