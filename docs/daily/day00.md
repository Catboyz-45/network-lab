# Day 00: Setup lab

วันที่: 2026-12-18

## เป้าหมาย

เตรียม lab บน MacBook Air M4 ให้พร้อมก่อนวันที่ 1

## สิ่งที่ทำ

- ติดตั้ง QEMU 11.2 (Homebrew) ใช้ HVF ของ Apple Silicon
- โหลด Ubuntu 24.04 arm64 cloud image (`noble-server-cloudimg-arm64.img`, 577MB) ตรวจ SHA256 ผ่าน
- สร้าง SSH key เฉพาะ lab ที่ `~/.ssh/lab_ed25519` (ไม่อยู่ใน repo)
- เขียน `scripts/lab-vm.sh` สร้าง VM แบบ linked clone + cloud-init (user `lab`, login ด้วย key เท่านั้น, ลง net-tools tcpdump nmap dnsutils curl traceroute)
- สร้าง VM 3 ตัวบน lab-lan: hq-dns01 (1GB, 10.99.0.10), hq-pc01 (512MB, 10.99.0.11), hq-pc02 (512MB, 10.99.0.12)
  IP `10.99.0.0/24` เป็นแค่ IP ทดสอบ จะเปลี่ยนตาม IP plan วันที่ 2
- ติดตั้ง Wireshark 5.0.1 (รวม tshark และ ChmodBPF) และ GNS3 3.0.6 ผ่าน Homebrew
- VPCS / ubridge / dynamips ใน GNS3 เป็น x86_64 รันผ่าน Rosetta 2 ได้

## ผลทดสอบ

| ทดสอบ | คาดหวัง | ผลจริง | ผ่าน |
|---|---|---|---|
| SSH จาก Mac เข้า VM ทั้ง 3 ตัว | เข้าได้ | เข้าได้ | ✅ |
| hq-pc01 ping hq-pc02 ผ่าน lab0 | 0% loss | 0% loss, ~0.6ms | ✅ |
| hq-pc01 ping hq-dns01 ผ่าน lab0 | 0% loss | 0% loss, ~0.7ms | ✅ |
| capture บน lab0 ของ hq-dns01 | เห็น ARP + ICMP request/reply | เห็นครบ | ✅ |
| lab-lan ไม่ผูกกับ network จริง | มีแค่ socket 127.0.0.1 / Unix socket | ตรงตามคาด | ✅ |
| tshark อ่าน pcap ของ ping | เห็น MAC, IP, TTL, ICMP type 8/0 | เห็นครบ | ✅ |
| capture สดจาก VM ผ่าน SSH (tcpdump → pcap) | เห็น echo request/reply | เห็นครบ | ✅ |
| VPCS ของ GNS3 2 ตัวต่อกันด้วย UDP แล้ว ping | 0% loss | 3/3, ~0.4ms | ✅ |

## Config ที่เปลี่ยน

- `scripts/lab-vm.sh` (ยังไม่มี config อุปกรณ์ เริ่มวันที่ 3)

## ปัญหาที่เจอ

- ลองใช้ `-netdev socket,mcast=...` ของ QEMU ทำ lab-lan แล้ว ping ไม่ผ่าน (ARP FAILED) เพราะ macOS ส่ง multicast `224.0.0.0/4` ออกทาง en0 ไม่วนใน loopback
  → ปิด VM ทันที แล้วเปลี่ยนไปใช้ `vde_switch` ที่ต่อกันด้วย Unix socket แทน ping ผ่าน

## Feedback จากพี่เลี้ยง

## Checklist ส่งมอบวันที่ 0

- [x] VM 3 ตัวรันพร้อมกัน (ยังต้องแคปหน้าจอผล `scripts/lab-vm.sh list`)
- [x] SSH จากเครื่อง host เข้า VM ได้
- [x] VM ping กันเองใน `lab-lan` ได้
- [x] Wireshark ติดตั้งแล้วและอ่าน capture ได้ (ยังต้องเปิดใน Wireshark GUI แล้วแคปภาพ)
- [ ] GNS3: VPCS ทำงานได้แล้ว (ทดสอบนอก GUI) ยังต้องสร้างโปรเจกต์ใน GNS3 GUI ใส่ VPCS 2 ตัวแล้ว ping

## อัปเดต 2026-12-21: ประหยัดดิสก์

- เปลี่ยน hq-pc01, hq-pc02 จาก Ubuntu เป็น Alpine 3.25 (RAM 256MB, ดิสก์ตัวละ ~52MB) NIC lab ชื่อ `eth1`
- บีบดิสก์ hq-dns01 ด้วย `lab-vm.sh compact` จาก 3.5GB เหลือ 562MB
- `~/lab` ทั้งหมดลดจาก 11GB เหลือ 1.6GB ทดสอบ ping ระหว่างทั้ง 3 ตัวใหม่แล้ว 0% loss

## วิธีดู capture สดใน Wireshark

```bash
scripts/lab-vm.sh ssh hq-pc02 'sudo tcpdump -U -i eth1 -w -' | /Applications/Wireshark.app/Contents/MacOS/Wireshark -k -i -
```

แล้วสั่ง ping จาก VM อีกตัว เช่น `scripts/lab-vm.sh ssh hq-pc01 'ping -c 3 10.99.0.12'`
