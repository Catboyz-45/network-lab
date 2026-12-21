# Day 01: OSI/TCP-IP + Wireshark

วันที่: 2026-12-21

## เป้าหมาย

จับ packet ของ ping, ARP, DNS และ HTTP แล้วอธิบายว่าแต่ละ field คืออะไร และอยู่ชั้นไหนของ OSI / TCP-IP

## สิ่งที่ทำ

- เปิด DNS กับ web server **ชั่วคราว** บน hq-dns01 (10.99.0.10) ด้วย `systemd-run` (หายเองเมื่อรีบูต VM)
  - DNS: `dnsmasq` ตอบ `web.lab.local → 10.99.0.10` อย่างเดียว
  - Web: `python3 -m http.server 80` เสิร์ฟหน้า `/srv/day01/index.html`
  - DNS ตัวจริงจะทำวันที่ 6
- จับ packet บน hq-pc01 (10.99.0.11) ที่ NIC `eth1` (lab-lan) ด้วย `tcpdump` แล้วเปิดดูใน Wireshark / tshark
- ล้าง ARP cache ก่อน (`ip neigh flush`) เพื่อให้เห็น ARP ตั้งแต่ต้น
- ตัด IPv6 ออก (`not ip6`) ให้ capture อ่านง่าย

ไฟล์ capture: `~/lab/captures/day01-lab.pcap` (22 packet, ไม่อยู่ใน repo)

```bash
# เปิดดูใน Wireshark
open -a Wireshark ~/lab/captures/day01-lab.pcap
```

## ภาพรวม: เกิดอะไรขึ้นบ้าง

```text
 No.  เวลา(s)  จาก → ไป                  โปรโตคอล  สรุป
  1   0.000   pc01 → Broadcast           ARP       Who has 10.99.0.10? Tell 10.99.0.11
  2   0.000   dns01 → pc01               ARP       10.99.0.10 is at 52:54:00:10:00:0a
 3-8  0-2     pc01 ↔ dns01               ICMP      ping 3 ครั้ง (request/reply)
  9   4.09    pc01 → dns01:53            DNS       query A web.lab.local
 10   4.09    dns01:53 → pc01            DNS       response A 10.99.0.10
11-12 5.19    dns01 ↔ pc01               ARP       dns01 เช็กว่า MAC ของ pc01 ยังถูกอยู่ไหม
13-15 6.11    pc01 ↔ dns01:80            TCP       3-way handshake (SYN, SYN-ACK, ACK)
 16   6.11    pc01 → dns01:80            HTTP      GET / HTTP/1.1
17-20 6.11    dns01:80 → pc01            HTTP      200 OK + หน้าเว็บ
21-22 6.11    pc01 ↔ dns01:80            TCP       ปิด connection (FIN)
```

## OSI กับ TCP/IP: โปรโตคอลที่จับได้อยู่ชั้นไหน

| OSI | TCP/IP | หน้าที่ | ที่เห็นใน capture นี้ | ที่อยู่ที่ใช้ |
|---|---|---|---|---|
| 7 Application<br>6 Presentation<br>5 Session | Application | ข้อมูลของโปรแกรม | DNS, HTTP | ชื่อ เช่น `web.lab.local` |
| 4 Transport | Transport | ส่งระหว่าง **โปรแกรม** ต่อโปรแกรม | TCP (HTTP), UDP (DNS) | **port** เช่น 53, 80 |
| 3 Network | Internet | ส่งระหว่าง **เครื่อง** ข้าม network ได้ | IPv4, ICMP | **IP** เช่น 10.99.0.11 |
| 2 Data Link | Link | ส่งใน **network เดียวกัน** (ช่วงเดียว) | Ethernet, ARP | **MAC** เช่น 52:54:00:10:00:0b |
| 1 Physical | Link | สัญญาณไฟฟ้า/แสง | (Wireshark มองไม่เห็น) | - |

- **ICMP** ใช้ IP ส่ง แต่ทำหน้าที่ช่วยชั้น 3 (แจ้งข้อผิดพลาด, ping) จึงนับเป็นชั้น 3
- **ARP** อยู่ระหว่างชั้น 2 กับ 3: ใช้ Ethernet ส่ง (ไม่มี IP header) แต่หน้าที่คือแปลง IP → MAC

### Encapsulation: packet หนึ่งตัวซ้อนกันยังไง (frame 3, ping request)

```text
┌─ Ethernet II (14 byte) ─ dst MAC 52:54:00:10:00:0a, src MAC 52:54:00:10:00:0b, type 0x0800 (IPv4)
│ ┌─ IPv4 header (20 byte) ─ src 10.99.0.11, dst 10.99.0.10, TTL 64, protocol 1 (ICMP)
│ │ ┌─ ICMP header (8 byte) ─ type 8 (echo request), id 19564, seq 1
│ │ │  └─ data 56 byte (16 byte เวลาที่ส่ง + 40 byte ข้อมูลเติม)
รวม 14 + 20 + 8 + 56 = 98 byte  ← ตรงกับ "98" ในคอลัมน์ Length ของ Wireshark
```

ทุกชั้นทำแบบเดียวกัน: ชั้นบนยัดข้อมูลของตัวเองเป็น **payload** ของชั้นล่าง และชั้นล่างมี field บอกว่าข้างในเป็นอะไร
(Ethernet บอกด้วย `Type`, IP บอกด้วย `Protocol`, TCP/UDP บอกด้วย `port`)

## 1. ARP (frame 1–2): หา MAC จาก IP

pc01 รู้ IP ของ dns01 แต่ Ethernet ต้องใช้ MAC ในการส่ง จึงตะโกนถามทุกเครื่อง

| Field | Frame 1 (Request) | Frame 2 (Reply) | ความหมาย |
|---|---|---|---|
| Ethernet Destination | `ff:ff:ff:ff:ff:ff` | `52:54:00:10:00:0b` | Request ส่ง **broadcast** ทุกเครื่องได้ยิน / Reply ส่งตรงถึงคนถาม |
| Ethernet Source | `52:54:00:10:00:0b` | `52:54:00:10:00:0a` | MAC ของคนส่ง |
| Ethernet Type | `0x0806` | `0x0806` | ข้างในเป็น ARP |
| Hardware type | 1 | 1 | Ethernet |
| Protocol type | `0x0800` | `0x0800` | ถามหา MAC ของ IPv4 |
| Hardware / Protocol size | 6 / 4 | 6 / 4 | MAC ยาว 6 byte, IPv4 ยาว 4 byte |
| Opcode | **1 (request)** | **2 (reply)** | |
| Sender MAC / IP | `…:0b` / 10.99.0.11 | `…:0a` / 10.99.0.10 | |
| Target MAC / IP | `00:00:00:00:00:00` / 10.99.0.10 | `…:0b` / 10.99.0.11 | ตอนถามยังไม่รู้ MAC จึงเป็น 0 |
| Frame length | 42 byte | 60 byte | ดูข้อสังเกตด้านล่าง |

![ARP request (frame 1)](day01-img/01-arp-request.png)

![ARP reply (frame 2)](day01-img/02-arp-reply.png)

**อ่าน byte ของ frame 1 (ช่องล่างของภาพแรก)**

```text
ff ff ff ff ff ff   Ethernet dst = broadcast
52 54 00 10 00 0b   Ethernet src = pc01
08 06               Ethernet type = ARP
00 01               Hardware type = Ethernet
08 00               Protocol type = IPv4
06 04               Hardware size 6, Protocol size 4
00 01               Opcode = request
52 54 00 10 00 0b   Sender MAC
0a 63 00 0b         Sender IP = 10.99.0.11  (0a=10, 63=99, 00=0, 0b=11)
00 00 00 00 00 00   Target MAC = ยังไม่รู้
0a 63 00 0a         Target IP = 10.99.0.10
```

**ข้อสังเกต**
- 42 = Ethernet header 14 + ARP 28 byte แต่ Ethernet บังคับขั้นต่ำ 60 byte (ไม่รวม FCS)
  frame ที่ **เราส่ง** ถูกจับก่อน NIC เติม padding จึงเห็น 42 ส่วน frame ที่ **รับเข้ามา** ถูกเติมแล้วจึงเห็น 60
- ในภาพที่สอง Wireshark แสดงส่วนที่เติมเป็น **Trailer** ยาว 18 byte (42 + 18 = 60)
  byte แรก ๆ ไม่ใช่ 0 ทั้งหมด (`0e 6b 01 …`) เพราะเป็นเศษข้อมูลที่ค้างใน buffer ไม่มีความหมาย ฝั่งรับไม่สนใจส่วนนี้
- **Frame 11–12:** อีก 5 วินาทีต่อมา dns01 ส่ง ARP request ไปหา pc01 แบบ **unicast** (ไม่ใช่ broadcast)
  เป็นการเช็กว่า MAC ใน ARP cache ยังใช้ได้ (Linux ทำเมื่อข้อมูลใน cache เริ่มเก่า)
- ดู ARP cache ได้ด้วย `ip neigh` (Linux) หรือ `arp -a` (Mac/Windows)

## 2. ICMP / ping (frame 3–8)

### IPv4 header (frame 3 vs 4)

| Field | Frame 3 (request) | Frame 4 (reply) | ความหมาย |
|---|---|---|---|
| Version | 4 | 4 | IPv4 |
| Header length | 20 byte | 20 byte | ไม่มี option |
| DSCP/ECN | `0x00` | `0x00` | ความสำคัญของ packet (QoS) ปกติเป็น 0 |
| Total length | 84 | 84 | IP header 20 + ICMP 8 + data 56 |
| Identification | `0x623a` | `0x64b0` | เลขประจำ packet ใช้ประกอบชิ้นที่ถูกแบ่ง (fragment) |
| Flags: Don't Fragment | ตั้ง | ไม่ตั้ง | ห้าม router แบ่ง packet (แต่ละ OS ตั้งไม่เหมือนกัน) |
| Fragment offset | 0 | 0 | ไม่ได้ถูกแบ่ง |
| **TTL** | **64** | **64** | ผ่าน router ได้อีกกี่ตัว ทุก router ลบ 1 ถึง 0 ทิ้ง (กัน loop) |
| Protocol | 1 | 1 | ข้างในเป็น ICMP (TCP=6, UDP=17) |
| Header checksum | `0xc394` | `0x011f` | ตรวจว่า header เสียไหม ทุก router คำนวณใหม่เพราะ TTL เปลี่ยน |
| Source / Destination | 10.99.0.11 → 10.99.0.10 | 10.99.0.10 → 10.99.0.11 | |

- TTL ยังเป็น 64 ทั้งไปและกลับ เพราะอยู่ network เดียวกัน **ไม่ผ่าน router** (Linux เริ่มที่ 64, Windows เริ่มที่ 128)
- วันที่ 4–5 เมื่อมี router คั่น จะเห็น TTL ลดลง

### ICMP

| Field | Request | Reply | ความหมาย |
|---|---|---|---|
| Type | **8** | **0** | 8 = Echo Request, 0 = Echo Reply (3 = ปลายทางไปไม่ถึง, 11 = TTL หมด) |
| Code | 0 | 0 | รายละเอียดย่อยของ type |
| Identifier | 19564 | 19564 | เลขของโปรเซส ping ใช้จับคู่ reply กับคนส่ง |
| Sequence | 1, 2, 3 | 1, 2, 3 | ลำดับครั้งที่ ping ถ้าเลขขาดไป = packet หาย |
| Data | 56 byte | 56 byte | reply ส่งข้อมูลเดิมกลับมา ใช้คำนวณ RTT |

- ICMP **ไม่มี port** เพราะอยู่ชั้น 3 ไม่ใช่ชั้น 4
- RTT ใน capture นี้ประมาณ 0.1–0.8 ms (VM ในเครื่องเดียวกัน)

![ICMP echo request (frame 3)](day01-img/03-icmp-echo-request.png)

ในภาพ: กาง IPv4 ให้เห็น TTL 64, Protocol ICMP (1) และกาง ICMP ให้เห็น Type 8, Identifier, Sequence และบรรทัด `[Response frame: 4]` ที่ Wireshark จับคู่ให้

## 3. DNS (frame 9–10): แปลงชื่อเป็น IP

| Field | Query (9) | Response (10) | ความหมาย |
|---|---|---|---|
| UDP src → dst port | 40211 → **53** | **53** → 40211 | DNS ใช้ port 53, ฝั่ง client สุ่ม port ชั่วคราว |
| UDP length | 62 | 66 | UDP header 8 byte + ข้อมูล DNS |
| Transaction ID | `0x8262` | `0x8262` | ใช้จับคู่คำถามกับคำตอบ |
| Flags | `0x0120` | `0x8580` | ดูตารางถัดไป |
| Questions / Answers / Additional | 1 / 0 / 1 | 1 / 1 / 1 | Additional 1 ตัวคือ OPT (EDNS) ไม่ใช่คำตอบ |
| Query | `web.lab.local`, type **A**, class IN | (ถามซ้ำให้ดู) | A = ขอ IPv4 (AAAA = IPv6) |
| Answer | - | `web.lab.local A 10.99.0.10`, TTL 0 | TTL ของ DNS = เก็บใน cache ได้กี่วินาที (dnsmasq ตั้ง 0 = ห้ามเก็บ) |
| Response time | - | 0.48 ms | |

Flags ของ response `0x8580`:

| บิต | ค่า | ความหมาย |
|---|---|---|
| QR | 1 | นี่คือคำตอบ (query เป็น 0) |
| Opcode | 0 | query ปกติ |
| AA | 1 | ตอบจาก zone ของตัวเอง (authoritative) |
| RD | 1 | client ขอให้หาต่อให้ถ้าไม่รู้ (recursion desired) |
| RA | 1 | server หาต่อให้ได้ (recursion available) |
| Rcode | 0 | NOERROR (3 = NXDOMAIN ไม่มีชื่อนี้) |

- DNS ใช้ **UDP** เพราะคำถามสั้น ถามตอบครั้งเดียว ไม่ต้องเสียเวลา handshake (ถ้าคำตอบใหญ่มากจะสลับไปใช้ TCP 53)
- IP **ชั้น 3** ไม่ต้องใช้ DNS เลย DNS เป็นแค่โปรแกรมชั้น 7 ที่ช่วยให้คนใช้ชื่อแทนตัวเลข

![DNS response (frame 10)](day01-img/04-dns-response.png)

ในภาพ: UDP src port 53, Flags `0x8580` กางทีละบิต, และ Answers `web.lab.local: type A, addr 10.99.0.10`

## 4. TCP + HTTP (frame 13–22)

### 3-way handshake

| Frame | ทิศ | Flags | Seq | Ack | Window | หมายเหตุ |
|---|---|---|---|---|---|---|
| 13 | pc01:40946 → dns01:80 | **SYN** | 0 | - | 64240 | ขอเปิด connection, MSS 1460, window scale 7 |
| 14 | dns01:80 → pc01 | **SYN, ACK** | 0 | 1 | 65160 | ตกลง + ขอเปิดฝั่งตัวเองด้วย |
| 15 | pc01 → dns01 | **ACK** | 1 | 1 | 502 (×128 = 64256) | เปิดเสร็จ |

- **Seq 0 เป็นเลข relative** ที่ Wireshark ลบให้ดูง่าย เลขจริง (ISN) สุ่มมา: pc01 = 1116525584, dns01 = 381622274
- **Ack = เลข byte ถัดไปที่อยากได้** SYN นับเป็น 1 byte จึง ack = 1
- **MSS 1460** = MTU 1500 − IP header 20 − TCP header 20 = ข้อมูลสูงสุดต่อ segment
- **Window** = รับได้อีกกี่ byte ก่อนต้องรอ ack ค่าในหัวถูกคูณด้วย 2^7 = 128 (window scale ที่ตกลงตอน SYN)
- TCP header ยาว 40 byte ตอน SYN (มี option เยอะ) และ 32 byte หลังจากนั้น (เหลือ option timestamp)

![TCP SYN (frame 13)](day01-img/05-tcp-syn.png)

ในภาพ: Flags `0x002` มีแค่ **Syn: Set** บิตอื่นเป็น Not set, Seq 0 (relative) กับ raw 1116525584, Header length 40 byte และ Options เริ่มด้วย MSS 1460

### ส่งข้อมูล HTTP

| Frame | ทิศ | Flags | Seq | Ack | ข้อมูล (byte) | เนื้อหา |
|---|---|---|---|---|---|---|
| 16 | pc01 → dns01 | PSH, ACK | 1 | 1 | 77 | `GET / HTTP/1.1`, `Host: web.lab.local`, `User-Agent: curl/8.24.0` |
| 17 | dns01 → pc01 | ACK | 1 | **78** | 0 | ได้แล้ว 77 byte (1 + 77 = 78) |
| 18 | dns01 → pc01 | PSH, ACK | 1 | 78 | 185 | `HTTP/1.0 200 OK`, `Server: SimpleHTTP/0.6 Python/3.12.3`, `Content-Type: text/html`, `Content-Length: 41` |
| 19 | pc01 → dns01 | ACK | 78 | **186** | 0 | ได้ header แล้ว |
| 20 | dns01 → pc01 | PSH, ACK, **FIN** | 186 | 78 | 41 | ตัวหน้าเว็บ 41 byte + ขอปิดฝั่ง server |
| 21 | pc01 → dns01 | ACK, **FIN** | 78 | **228** | 0 | 186 + 41 + 1 (FIN) = 228, และขอปิดฝั่ง client |
| 22 | dns01 → pc01 | ACK | 228 | **79** | 0 | ปิดเรียบร้อย |

- **การปิด connection** ปกติมี 4 ขั้น (FIN → ACK → FIN → ACK) ในที่นี้ server ส่ง FIN ไปพร้อมข้อมูลก้อนสุดท้าย และ client ตอบ ACK กับ FIN พร้อมกัน จึงเหลือ 3 packet
- Server ปิดเองทันทีเพราะตอบเป็น **HTTP/1.0** (1 request ต่อ 1 connection) ถ้าเป็น HTTP/1.1 จะเปิด connection ค้างไว้ใช้ต่อได้
- **Port 40946** ฝั่ง client เป็น port ชั่วคราว (ephemeral) ที่ OS สุ่มให้ ส่วน 80 คือ port มาตรฐานของ HTTP
- HTTP ไม่เข้ารหัส อ่านทุกอย่างได้ใน Wireshark (คลิกขวา → Follow → TCP Stream) ถ้าเป็น HTTPS จะเห็นแค่ข้อมูลที่เข้ารหัส

![HTTP GET (frame 16)](day01-img/06-http-get.png)

ในภาพ: HTTP request แยกเป็น Method `GET`, URI `/`, Version `HTTP/1.1` และ header แต่ละบรรทัดจบด้วย `\r\n` (บรรทัดว่าง `\r\n` = จบ header) ช่อง byte ด้านล่างอ่านเป็นตัวอักษรได้ตรง ๆ

![Follow TCP Stream](day01-img/07-follow-tcp-stream.png)

ในภาพ: Follow TCP Stream ต่อข้อมูลทุก segment ของ connection นี้เป็นข้อความเดียว สีส้ม = client ส่ง (request), สีน้ำเงิน = server ตอบ (response + หน้าเว็บ 41 byte) เมนูอยู่ที่ Analyze → Follow → TCP Stream

### TCP กับ UDP ต่างกันยังไง (จากที่เห็นจริง)

| | TCP (HTTP) | UDP (DNS) |
|---|---|---|
| ต้องเปิด connection ก่อนไหม | ใช่ (3 packet) | ไม่ |
| รู้ไหมว่าอีกฝั่งได้รับ | รู้ (ACK) | ไม่รู้ (โปรแกรมต้องถามซ้ำเอง) |
| เรียงลำดับ / ส่งซ้ำให้ | ทำให้ (Seq) | ไม่ทำ |
| header | 20–60 byte | 8 byte |
| packet ทั้งหมดในงานนี้ | 10 | 2 |

## ภาพที่ต้องแคปส่ง (ทำใน Wireshark GUI)

เปิดไฟล์ด้วย `open -a Wireshark ~/lab/captures/day01-lab.pcap` แล้วพิมพ์ filter ช่องด้านบน
แคปให้เห็น 3 ส่วน: รายการ packet, รายละเอียด (กาง field ที่อธิบาย), และ byte ด้านล่าง

| ภาพ | Filter | คลิก frame | กางส่วนไหน |
|---|---|---|---|
| ARP | `arp` | 1 และ 2 | Ethernet II, Address Resolution Protocol |
| ping | `icmp` | 3 | Internet Protocol Version 4, ICMP |
| DNS | `dns` | 10 | User Datagram Protocol, Domain Name System → Flags, Answers |
| TCP handshake | `tcp.flags.syn == 1` | 13 | Transmission Control Protocol → Flags, Options |
| HTTP | `http` | 16 | Hypertext Transfer Protocol |
| ทั้ง stream | คลิกขวา frame 16 → Follow → TCP Stream | - | เห็น request + response เป็นข้อความ |

ภาพทั้งหมดอยู่ใน `docs/daily/day01-img/` และแทรกไว้ใต้หัวข้อของแต่ละโปรโตคอลด้านบนแล้ว

## ผลทดสอบ

| ทดสอบ | คาดหวัง | ผลจริง | ผ่าน |
|---|---|---|---|
| จับ ARP request/reply | เห็นครบ 2 frame | frame 1–2 (+ unicast probe 11–12) | ✅ |
| จับ ping | request/reply 3 คู่ | frame 3–8, 0% loss | ✅ |
| จับ DNS | query + response ได้ 10.99.0.10 | frame 9–10, NOERROR | ✅ |
| จับ HTTP | handshake, GET, 200 OK, ปิด connection | frame 13–22 | ✅ |
| ภาพ capture ใน Wireshark | 6 ภาพตามตารางด้านบน | ครบ 7 ภาพ (ARP 2 + ping, DNS, TCP SYN, HTTP, Follow Stream) | ✅ |

## คำถามทบทวน (ลองตอบเองก่อนกางดูเฉลย)

<details>
<summary>1. ทำไม ARP request ส่งไปที่ ff:ff:ff:ff:ff:ff แต่ reply ส่งตรงกลับมา?</summary>

ตอนถามยังไม่รู้ว่า IP นั้นอยู่ที่ MAC ไหน จึงต้อง broadcast ให้ทุกเครื่องใน network ได้ยิน
แต่คนตอบรู้ MAC ของคนถามแล้ว (อยู่ใน Sender MAC) จึงตอบตรงได้เลย
</details>

<details>
<summary>2. ถ้า ping เครื่องที่อยู่คนละ network (ผ่าน router) ARP จะถามหา MAC ของใคร?</summary>

ถามหา MAC ของ **default gateway (router)** ไม่ใช่ของปลายทาง เพราะ Ethernet ส่งได้แค่ใน network เดียวกัน
IP ปลายทางใน IP header ยังเป็นเครื่องปลายทางเหมือนเดิม แต่ MAC ปลายทางใน Ethernet header เปลี่ยนเป็น router (จะเห็นวันที่ 4)
</details>

<details>
<summary>3. TTL ใน reply เป็น 64 แปลว่าอะไร? ถ้าเห็น 57 ล่ะ?</summary>

64 = อีกฝั่งเป็น Linux และไม่ผ่าน router เลย
57 = น่าจะเริ่มที่ 64 แล้วผ่าน router มา 7 ตัว (คำสั่ง `traceroute` อาศัย TTL หมดทีละ hop)
</details>

<details>
<summary>4. ทำไม DNS ใช้ UDP แต่ HTTP ใช้ TCP?</summary>

DNS ถามตอบสั้น ๆ ครั้งเดียว ถ้าหายก็ถามใหม่ได้ ใช้ UDP เร็วกว่า (2 packet)
HTTP ส่งข้อมูลยาวและต้องได้ครบถูกลำดับ จึงใช้ TCP ที่มี handshake, ACK และส่งซ้ำให้
</details>

<details>
<summary>5. Frame 17 มี Ack = 78 ได้มายังไง?</summary>

pc01 เริ่มที่ seq 1 แล้วส่ง GET มา 77 byte → byte ถัดไปที่ dns01 รอคือ 1 + 77 = 78
Ack ของ TCP บอกเสมอว่า "ได้ถึงตรงนี้แล้ว ส่ง byte ที่เท่านี้มาต่อ"
</details>

<details>
<summary>6. ถ้าพิมพ์ชื่อเว็บแล้วเข้าไม่ได้ แต่พิมพ์ IP ตรง ๆ แล้วเข้าได้ ปัญหาอยู่ชั้นไหน?</summary>

อยู่ที่ **DNS** (ชั้น 7) เพราะชั้น 1–4 ทำงานปกติ (เข้าด้วย IP ได้) ใน Wireshark จะเห็น DNS query ไม่มี response หรือได้ rcode 3 (NXDOMAIN)
</details>

<details>
<summary>7. Port ใน TCP/UDP ต่างจาก IP ยังไง?</summary>

IP บอกว่าส่งไป **เครื่องไหน** port บอกว่าส่งไป **โปรแกรมไหน** บนเครื่องนั้น (53 = DNS, 80 = HTTP, 22 = SSH)
ICMP กับ ARP ไม่มี port เพราะไม่ได้ส่งถึงโปรแกรม แต่จัดการโดย OS เอง
</details>

## วิธีทำซ้ำ

```bash
# 1) เปิด DNS + web ชั่วคราวบน hq-dns01
scripts/lab-vm.sh ssh hq-dns01 'sudo systemd-run --unit=day01-dns /usr/sbin/dnsmasq --keep-in-foreground \
  --listen-address=10.99.0.10 --bind-interfaces --no-resolv --no-hosts --address=/web.lab.local/10.99.0.10 --log-queries'
scripts/lab-vm.sh ssh hq-dns01 'sudo systemd-run --unit=day01-web /usr/bin/python3 -m http.server 80 --bind 10.99.0.10 --directory /srv/day01'

# 2) จับ packet บน hq-pc01 ส่งเข้า Wireshark สด ๆ
scripts/lab-vm.sh ssh hq-pc01 'sudo tcpdump -U -i eth1 -w - not ip6' | /Applications/Wireshark.app/Contents/MacOS/Wireshark -k -i -

# 3) อีกแท็บ: สร้าง traffic
scripts/lab-vm.sh ssh hq-pc01 'sudo ip neigh flush dev eth1; ping -c 3 10.99.0.10; \
  dig @10.99.0.10 web.lab.local; curl -H "Host: web.lab.local" http://10.99.0.10/'

# 4) ปิด service ชั่วคราว
scripts/lab-vm.sh ssh hq-dns01 'sudo systemctl stop day01-dns day01-web'
```

## ปัญหาที่เจอ

- ไม่มี

## Feedback จากพี่เลี้ยง
