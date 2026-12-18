# lab-notes

## User ใน lab

| เครื่อง | user | วิธี login | หมายเหตุ |
|---|---|---|---|
| hq-dns01, hq-pc01, hq-pc02 | lab | SSH key `~/.ssh/lab_ed25519` | ไม่มีรหัสผ่าน (ปิด password login), sudo ไม่ต้องใส่รหัส |

## ปัญหาที่เจอและวิธีแก้

| วันที่ | วัน | อาการ | สาเหตุ | วิธีแก้ |
|---|---|---|---|---|
| 2026-12-18 | 0 | VM ping กันใน lab-lan ไม่ได้ ARP FAILED | QEMU multicast socket บน macOS ออกทาง en0 ไม่วนใน loopback | เปลี่ยนไปใช้ vde_switch (Unix socket) |
