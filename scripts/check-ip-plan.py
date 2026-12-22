#!/usr/bin/env python3
"""ตรวจ docs/ip-plan.md: subnet ถูกต้อง ไม่ทับกัน และ IP ทุกตัวอยู่ใน subnet ที่เขียนไว้

ใช้: python3 scripts/check-ip-plan.py
"""
import re
import sys
from ipaddress import ip_address, ip_interface, ip_network
from pathlib import Path

BLOCK = ip_network("192.168.0.0/22")
DEPARTMENTS = ["Office (HQ)", "Server (HQ)", "Guest (HQ)", "สาขา"]  # ต้องมี gateway และ DHCP
text = (Path(__file__).parent.parent / "docs/ip-plan.md").read_text(encoding="utf-8")
errors = []


def table(heading):
    """คืนแถวของตารางใต้หัวข้อ เป็น list ของ dict"""
    part = text.split(f"\n## {heading}\n", 1)[1].split("\n## ", 1)[0]
    rows = [[c.strip(" `*") for c in line.strip().strip("|").split("|")]
            for line in part.splitlines() if line.startswith("|")]
    for r in rows[2:]:
        if len(r) != len(rows[0]):
            errors.append(f"{r[0]}: จำนวนช่องในตารางไม่ครบ")
    return [dict(zip(rows[0], r)) for r in rows[2:] if len(r) == len(rows[0])]


def check(ok, message):
    if not ok:
        errors.append(message)


def usable(ip, net):
    return ip in net and ip not in (net.network_address, net.broadcast_address)


nets, gateways, pools, vlans = {}, {}, {}, {}


def check_subnet(name, row):
    net = ip_network(row["Subnet"])  # ValueError ถ้าไม่ได้เริ่มที่ network address
    for other, o in nets.items():
        check(not net.overlaps(o), f"{name}: {net} ทับกับ {other} {o}")
    check(name not in nets, f"{name}: ชื่อซ้ำ")
    nets[name] = net
    hosts = net.num_addresses - 2
    print(f"{str(net):20} ใช้ได้ {hosts:3}  {name}")
    check(net.subnet_of(BLOCK), f"{name}: {net} อยู่นอก {BLOCK}")
    check(row["Mask"] == str(net.netmask), f"{name}: mask ต้องเป็น {net.netmask}")
    check(row["host ที่ใช้ได้"] == str(hosts), f"{name}: host ที่ใช้ได้ต้องเป็น {hosts}")
    check(row["Broadcast"] == str(net.broadcast_address), f"{name}: broadcast ต้องเป็น {net.broadcast_address}")

    if row["VLAN"] != "-":
        check(row["VLAN"] not in vlans, f"{name}: VLAN {row['VLAN']} ซ้ำกับ {vlans.get(row['VLAN'])}")
        vlans[row["VLAN"]] = name
    if row["Gateway"] != "-":
        gateways[name] = ip_address(row["Gateway"])
        check(usable(gateways[name], net), f"{name}: gateway {gateways[name]} ใช้ไม่ได้ใน {net}")
    if row["ช่วง DHCP"] != "-":
        lo, hi = map(ip_address, re.split(r"\s*–\s*", row["ช่วง DHCP"]))
        pools[name] = (lo, hi)
        check(usable(lo, net) and usable(hi, net) and lo <= hi, f"{name}: ช่วง DHCP {lo} – {hi} ใช้ไม่ได้ใน {net}")


owners = {}


def check_static(who, row):
    iface = ip_interface(row["IP"])
    label = row["Network"]
    check(nets.get(label) == iface.network, f"{who}: {iface} ไม่ตรงกับ subnet ของ {label}")
    vlan = re.fullmatch(r"VLAN (\d+)", row["Interface"])
    if vlan:
        check(vlans.get(vlan[1]) == label, f"{who}: VLAN ไม่ตรงกับ {label}")
    check(usable(iface.ip, iface.network), f"{who}: {iface.ip} เป็น network/broadcast address")
    check(iface.ip not in owners, f"{who}: {iface.ip} ซ้ำกับ {owners.get(iface.ip)}")
    owners[iface.ip] = who


for heading, func in (("Subnet", check_subnet), ("IP แบบ static", check_static)):
    for row in table(heading):
        name = row.get("แผนก") or f'{row.get("เครื่อง")} {row.get("Interface")}'
        try:
            func(name, row)
        except (ValueError, KeyError) as e:
            errors.append(f"{name}: อ่านค่าไม่ได้ ({e})")

for name in DEPARTMENTS:
    check(name in nets, f"{name}: ไม่มี subnet")
    check(name in gateways, f"{name}: ไม่มี gateway")
    check(name in pools, f"{name}: ไม่มีช่วง DHCP")
for name, gw in gateways.items():
    check(gw in owners, f"{name}: gateway {gw} ไม่มีเครื่องไหนถืออยู่ในตาราง static")
for name, (lo, hi) in pools.items():
    for ip, who in owners.items():
        check(not (ip.version == lo.version and lo <= ip <= hi), f"{who}: {ip} อยู่ในช่วง DHCP ของ {name}")

used = sum(n.num_addresses for n in nets.values())
print(f"\nใช้ {used} จาก {BLOCK.num_addresses} address เหลือ {BLOCK.num_addresses - used}, static {len(owners)} IP")
for e in errors:
    print("❌", e)
print("❌ ไม่ผ่าน" if errors else "✅ ผ่านทุกข้อ")
sys.exit(bool(errors))
