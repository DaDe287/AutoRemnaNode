#!/bin/bash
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

read -r -p 'Введите IP или домен админ панели: ' ip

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

sudo apt update && sudo apt upgrade -y
# Install Nginx from the signed official stable repository, not Ubuntu's stock package.
umask 022
(
    set -euo pipefail

    . /etc/os-release
    if [[ "$ID" != ubuntu ]]; then
        echo 'This installer expects Ubuntu.' >&2
        exit 1
    fi
    case "$VERSION_CODENAME" in
        jammy|noble|resolute) ;;
        *) echo "Unsupported Ubuntu release: $VERSION_CODENAME" >&2; exit 1 ;;
    esac

    sudo apt-get install -y certbot dnsutils curl python3 git gnupg2 ca-certificates lsb-release ubuntu-keyring

    keydir=$(mktemp -d)
    trap 'rm -rf "$keydir"' EXIT
    curl -fsSL --proto '=https' https://nginx.org/keys/nginx_signing.key -o "$keydir/signing.key"
    gpg --batch --homedir "$keydir" --import "$keydir/signing.key"
    fingerprints=(
        8540A6F18833A80E9C1653A42FD21310B49F6B46
        573BFD6B3D8FBC641079A6ABABF5BD827BD9BF62
        9E9BE90EACBCDE69FE9B204CBCDCD8A38D88A2B3
    )
    for fingerprint in "${fingerprints[@]}"; do
        gpg --batch --homedir "$keydir" --list-keys "$fingerprint" >/dev/null
    done
    gpg --batch --homedir "$keydir" --export "${fingerprints[@]}" > "$keydir/nginx-archive-keyring.gpg"
    sudo install -m 0644 "$keydir/nginx-archive-keyring.gpg" /usr/share/keyrings/nginx-archive-keyring.gpg

    printf 'deb [signed-by=/usr/share/keyrings/nginx-archive-keyring.gpg] https://nginx.org/packages/ubuntu %s nginx\n' "$VERSION_CODENAME" |
        sudo tee /etc/apt/sources.list.d/nginx.list >/dev/null

    sudo tee /etc/apt/preferences.d/99nginx >/dev/null <<'NGINX_PIN'
Package: nginx nginx-*
Pin: origin nginx.org
Pin-Priority: 900
NGINX_PIN

    sudo apt-get -o APT::Update::Error-Mode=any update
    nginx_version=$(apt-cache madison nginx | awk '/https:\/\/nginx\.org\/packages\/ubuntu/ {print $3; exit}')
    if [[ -z "$nginx_version" ]] || ! dpkg --compare-versions "$nginx_version" ge 1.30.9; then
        echo 'No patched Nginx >= 1.30.9 found in the official stable repository.' >&2
        exit 1
    fi

    sudo apt-get install -y "nginx=$nginx_version"
    nginx -v
)
if [[ $? -ne 0 ]]; then
    exit 1
fi

read -r -p 'Введите домен: ' domain
domain=${domain,,}
domain=${domain%.}

if [[ ! "$domain" =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]]; then
    echo 'Некорректный домен' >&2
    exit 1
fi

# Проверяем A и AAAA относительно IP сервера
PUBLIC4=$(curl -4fsS --max-time 8 https://api.ipify.org || true)
PUBLIC6=$(curl -6fsS --max-time 8 https://api64.ipify.org || true)

python3 - "$domain" "$PUBLIC4" "$PUBLIC6" <<'PY' || exit 1
import sys, subprocess, json, ipaddress

domain, public4, public6 = sys.argv[1:]

def addresses(values):
    result = set()
    for value in values:
        try:
            result.add(ipaddress.ip_address(value))
        except ValueError:
            pass
    return result

local = json.loads(subprocess.check_output(['ip', '-j', 'address']))
server_ips = addresses([public4, public6] + [
    a['local'] for interface in local
    for a in interface.get('addr_info', [])
    if a.get('scope') == 'global'
])
server_ips = {ip for ip in server_ips if ip.is_global}

dns_ips = set()
for record in ('A', 'AAAA'):
    output = subprocess.check_output(
        ['dig', '+short', '+time=3', '+tries=2', domain, record],
        text=True
    )
    dns_ips.update(addresses(output.splitlines()))

print('IP сервера:', ', '.join(map(str, server_ips)))
print('DNS домена:', ', '.join(map(str, dns_ips)))

if not dns_ips or not dns_ips.issubset(server_ips):
    sys.exit('ОШИБКА: домен не указывает на этот сервер')

print('Домен успешно проверен!')
PY

systemctl stop nginx
cd /opt/remnanode && docker compose stop

certbot certonly --standalone -d "$domain" \
    --non-interactive --agree-tos -m "webmaster@$domain" --no-eff-email || {
    docker compose start
    systemctl start nginx
    exit 1
}

cd /opt/remnanode && docker compose start

sudo tee /etc/nginx/conf.d/self-steal.conf > /dev/null <<EOF
server {
    listen 80;
    listen [::]:80;

    server_name $domain;

    return 301 https://\$host:8443\$request_uri;
}

server {
    listen 8443 ssl;
    listen [::]:8443 ssl;

    http2 on;

    server_name $domain;

    root /var/www/html;
    index index.html;

    ssl_certificate /etc/letsencrypt/live/$domain/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/$domain/privkey.pem;

    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_prefer_server_ciphers off;

    location / {
        try_files \$uri \$uri/ =404;
    }
}
EOF

sudo rm -f /etc/nginx/conf.d/default.conf /etc/nginx/sites-enabled/default /etc/nginx/sites-enabled/self-steal.conf

sudo sed -i.bak 's/^\([[:space:]]*\)worker_connections [0-9][0-9]*;[[:space:]]*$/\1worker_connections 65535;/' /etc/nginx/nginx.conf

nginx -t || exit 1

# Случайный выбор лендинга
landings=(
    "startbootstrap-grayscale"
    "startbootstrap-creative"
    "startbootstrap-landing-page"
)

landing=${landings[RANDOM % ${#landings[@]}]}
echo "Выбран лендинг: $landing"

cd /tmp
TMP_DIR=$(mktemp -d)
git clone --depth 1 "https://github.com/StartBootstrap/$landing.git" "$TMP_DIR/$landing" || exit 1

test -f "$TMP_DIR/$landing/dist/index.html" || exit 1

rm -rf /var/www/html
mkdir -p /var/www/html
cp -r "$TMP_DIR/$landing/dist/." /var/www/html/
rm -rf "$TMP_DIR"

systemctl restart nginx

mkdir -p /root/scripts/

sudo tee /root/scripts/renew-self-steal-serv.sh > /dev/null <<EOF
#!/bin/bash
systemctl stop nginx
cd /opt/remnanode && docker compose stop

certbot certonly --standalone -d "$domain" \\
    --non-interactive --agree-tos -m "webmaster@$domain" --no-eff-email --force-renewal

cd /opt/remnanode && docker compose start
systemctl start nginx
EOF

sudo apt install -y cron

echo '0 3 1 * * bash /root/scripts/renew-self-steal-serv.sh' >> /var/spool/cron/crontabs/root

echo "Готово: https://$domain:8443"
echo "Лендинг: $landing"

(
  set -e
  umask 077

  mkdir -p "$HOME/warp-wireguard"
  cd "$HOME/warp-wireguard"

  version=2.3.1
  binary="wgcf_${version}_linux_$(dpkg --print-architecture)"
  release="https://github.com/ViRb3/wgcf/releases/download/v${version}"

  curl -fLO "$release/$binary"
  curl -fLO "$release/checksums.txt"
  sha256sum --check --ignore-missing checksums.txt
  sudo install -m 0755 "$binary" /usr/local/bin/wgcf

  [ -s wgcf-account.toml ] || wgcf register
  wgcf generate
)

cat /root/warp-wireguard/wgcf-profile.conf
