mkdir .ssh
echo "Y" | sudo apt install nano
echo "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQCAcmmMnH+vVNPVMboGbLNIMNrJ1n0G3vzU4UbUHcOI5pJWmpYgE0vhaFRM1i4nC4sQMK+h3kBnnQXbBHqlw8PtKo24LZmKVbbW9TO66Rg2s4f4DDYOZI2qMNno775TkqRWLy9YJTCuLNOCyJrX5f4Xjt1Z9yvXpLyGnm9OpfA+svot8CIzbdjj6UAgcuosmXEU0rQNf/vTpJxdCwcSpghQ+D8rhap9y5MeE9XymNdyacR4gV4wBeefNopg95a1wZaTDr5xEYtn7HOVz3lPU7csnq0TeZqDDvxr36HecpOE95iyzuQhAK9OQ7CladmDX9KpUmACXf1UhoGEG4UuHr85 rsa-key-20250205" > .ssh/authorized_keys


cat > /etc/sysctl.d/99-vpn-tune.conf << 'EOF'
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.core.somaxconn = 65535
net.ipv4.tcp_max_syn_backlog = 8192
net.core.netdev_max_backlog = 16384
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_slow_start_after_idle = 0
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.ipv4.tcp_rmem = 4096 87380 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216
EOF
sysctl --system


sudo apt-get install ufw dnsutils -y

ufw --force reset
ufw default deny incoming
ufw default allow outgoing
for p in 22 80 443 8443; do ufw allow $p/tcp; done
ufw --force enable

curl -fsSL https://raw.githubusercontent.com/DaDe287/Traffic-Guard/refs/heads/main/install.sh | sudo bash

read -r -p 'Введите IP или домен: ' ip

while :; do
    port=$RANDOM
    if (( port >= 1024 && port <= 9999 &&
          port != 2222 && port % 1000 != 443 )); then
        break
    fi
done

echo "API-port ноды: $port"

if [[ -z "$ip" ]]; then
    printf 'IP или домен не указан\n' >&2
elif [[ "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ || "$ip" == *:* ]]; then
    sudo ufw allow from "$ip" to any port "$port" proto tcp
else
    domain="$ip"
    ip=$(dig +short A "$domain" | awk '/^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ { print; exit }')

    if [[ -n "$ip" ]]; then
        sudo ufw allow from "$ip" to any port "$port" proto tcp
    else
        printf 'Не удалось получить A-запись для %s\n' "$domain" >&2
    fi
fi


curl -fsSL https://get.docker.com | sh

echo "1" | sudo apt install nano

mkdir -p /opt/remnanode && cd /opt/remnanode || exit 1

IFS= read -r -s -p 'Введите SECRET_KEY ноды: ' secret_key </dev/tty
printf '\n'

if [[ ! "$secret_key" =~ ^[A-Za-z0-9+/=_-]+$ ]]; then
    echo 'SECRET_KEY отсутствует или имеет неверный формат' >&2
    exit 1
fi

umask 077
cat > docker-compose.yml <<EOF
services:
  remnanode:
    container_name: remnanode
    hostname: remnanode
    image: remnawave/node:latest
    network_mode: host
    restart: always
    cap_add:
      - NET_ADMIN
    ulimits:
      nofile:
        soft: 1048576
        hard: 1048576
    environment:
      NODE_PORT: "$port"
      SECRET_KEY: "$secret_key"
EOF

chmod 600 docker-compose.yml
unset secret_key

docker compose up -d
