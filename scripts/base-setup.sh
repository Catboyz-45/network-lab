#!/usr/bin/env bash
# รันบน VM ต้นแบบ (Ubuntu Server) ก่อนทำ snapshot clean-base
set -euo pipefail
sudo apt update && sudo apt -y upgrade
sudo apt -y install net-tools tcpdump nmap dnsutils curl traceroute
