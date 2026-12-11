echo "== name and IP";    hostname; hostname -I | awk '{print $1}'
echo "== processor";      uname -m
echo "== free disk";      df -h / | tail -1
echo "== clock synced?";  timedatectl | grep -E "synchronized|NTP"
echo "== ports in use";   ss -tln | grep -E ':(80|443|6443|10250) ' || echo "none of 80/443/6443/10250 in use"
echo "== old K3s?";       ls /usr/local/bin/k3s 2>/dev/null && echo "K3s already installed" || echo "no K3s"
echo "== Docker running"; docker ps --format '{{.Names}}' 2>/dev/null || echo "no docker (or no permission)"
