# IP Plan

Address block: `192.168.0.0/22` (192.168.0.0 – 192.168.3.255)

## Subnet

| แผนก | VLAN | Subnet | Mask | Gateway | ช่วง DHCP | จำนวน host ที่ใช้ได้ | หมายเหตุ |
|---|---|---|---|---|---|---|---|
| Office (HQ) | 10 | | | | | | |
| Server (HQ) | 20 | | | | | | IP แบบ static |
| Guest (HQ) | 30 | | | | | | ห้ามเข้า Server |
| สาขา | | | | | | | |
| DMZ | | | | | | | |
| ลิงก์ HQ–สาขา / VPN | | | | | | | |
| Management | | | | | | | |

## IP แบบ static

| เครื่อง | Interface | IP | VLAN / Network |
|---|---|---|---|
| hq-rtr01 | | | |
| hq-dns01 | | | |
| hq-web01 | | | |
| hq-mon01 | | | |
| br-rtr01 | | | |

## เหตุผลที่แบ่งแบบนี้

- _(อธิบายว่าเลือกขนาด subnet เท่าไร และเผื่อโตไว้เท่าไร)_
