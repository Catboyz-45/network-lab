# เอกสารออกแบบเครือข่าย

## 1. ความต้องการ

- HQ มี 3 แผนก: Office, Server, Guest และสาขามี 1 แผนก
- ทุกแผนกได้ IP จาก DHCP และใช้ DNS ภายในของบริษัท
- ออกอินเทอร์เน็ตผ่าน NAT และ Guest เข้าถึง Server ไม่ได้
- มี DMZ สำหรับ web server ที่ผ่าน Firewall อย่างมีนโยบาย
- HQ กับสาขาเชื่อมกันผ่าน VPN และมี Monitoring แจ้งเตือนเมื่อลิงก์ล่ม

## 2. Topology

![network diagram](../diagrams/network.png)

## 3. Addressing

ดู [ip-plan.md](ip-plan.md)

## 4. Switching และ VLAN

- สวิตช์ 2 ตัว (`hq-sw01`, `hq-sw02`) ต่อกันด้วย trunk 802.1Q ที่อนุญาตเฉพาะ VLAN 10, 20, 30, 99
- port ของเครื่องลูกเป็น access port VLAN เดียว
- trunk ไม่มี native VLAN: frame ที่ไม่มี tag ถูกทิ้ง และไม่ใช้ VLAN 1
- IP ของสวิตช์อยู่ใน VLAN 99 (Management) แยกจากผู้ใช้
- ใน lab ใช้ Linux bridge แทนสวิตช์จริง ผลทดสอบอยู่ใน [day03](daily/day03.md)

## 5. Routing (static → OSPF)

## 6. DHCP และ DNS

## 7. NAT และ ACL

## 8. Firewall และ DMZ

| # | Source | Destination | Port/Protocol | Action | เหตุผล |
|---|---|---|---|---|---|
| 1 | | | | | |

## 9. VPN

## 10. Monitoring

## 11. Hardening

- port ที่ปิด:
- SSH: ใช้ key อย่างเดียว
- syslog ส่งไปที่:

## 12. ข้อจำกัดและสิ่งที่ปรับจากแผน

- เครื่องเป็น Mac Apple Silicon (ARM64) จึงใช้ image ARM64 และใช้ QEMU + vde_switch แทน VirtualBox
- pfSense ไม่มีรุ่น ARM64: วางแผนใช้ Ubuntu + nftables เป็น firewall ในวันที่ 9
