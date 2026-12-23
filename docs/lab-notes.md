# lab-notes

## User ใน lab

| เครื่อง | user | วิธี login | หมายเหตุ |
|---|---|---|---|
| hq-dns01 (Ubuntu), hq-pc01, hq-pc02, hq-gst01, hq-sw01, hq-sw02 (Alpine) | lab | SSH key `~/.ssh/lab_ed25519` | ไม่มีรหัสผ่าน (ปิด password login), sudo ไม่ต้องใส่รหัส |

## ปัญหาที่เจอและวิธีแก้

| วันที่ | วัน | อาการ | สาเหตุ | วิธีแก้ |
|---|---|---|---|---|
| 2026-12-18 | 0 | VM ping กันใน lab-lan ไม่ได้ ARP FAILED | QEMU multicast socket บน macOS ออกทาง en0 ไม่วนใน loopback | เปลี่ยนไปใช้ vde_switch (Unix socket) |
| 2026-12-21 | 0 | ดิสก์ VM Ubuntu ตัวละ 3GB+ ทั้งที่เป็น linked clone พื้นที่ Mac เหลือ 19GB | ไฟล์ที่ลบใน VM (apt cache, snap, log) ไม่คืนพื้นที่ให้ไฟล์ qcow2 | เปิด `discard=unmap` แล้วเพิ่ม `lab-vm.sh compact` (fstrim + `qemu-img convert -B`) และใช้ Alpine เป็น client |
| 2026-12-21 | 0 | SSH เข้า VM Alpine ไม่ได้ Permission denied (publickey) | sshd ของ Alpine ไม่ใช้ PAM เลยไม่ให้ user ที่ password ถูก lock (`!`) login แม้ใช้ key | ตั้ง `hashed_passwd: "*"` และ `lock_passwd: false` ให้ user บน Alpine |
| 2026-12-23 | 3 | ทำ VLAN ไม่ได้ เพราะทุกเครื่องอยู่บน `vde_switch` วงเดียวกัน | ไม่มีสวิตช์ที่ตั้งค่า VLAN ราย port ได้ | ใช้ VM Alpine + Linux bridge เป็นสวิตช์ และต่อสายจุดต่อจุดตาม `scripts/cables.txt` |
