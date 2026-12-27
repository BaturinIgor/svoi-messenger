#!/bin/bash
# Ставит семейный сервер: Tuwunel (сообщения), LiveKit (звонки), Caddy (https).
# Повторный запуск безопасен: данные и ключи не пересоздаются.
set -uo pipefail
DIR=/opt/family
say() { echo "[family] $*" | tee /dev/console 2>/dev/null || echo "[family] $*"; }
retry() { local n; for n in $(seq 1 20); do "$@" && return 0; sleep 15; done; say "ОШИБКА: не выполнилось: $*"; return 1; }

mkdir -p $DIR/{data,caddy,site}
cd $DIR || exit 1

IP=${PUBLIC_IP:-}
for n in $(seq 1 40); do
  [ -n "$IP" ] && break
  IP=$(curl -sf -m 5 -H 'Metadata-Flavor: Google' http://169.254.169.254/computeMetadata/v1/instance/network-interfaces/0/access-configs/0/external-ip)
  [ -n "$IP" ] || IP=$(curl -4sf -m 5 https://ipv4.icanhazip.com)
  [ -n "$IP" ] || sleep 5
done
[ -n "$IP" ] || { say "ОШИБКА: у сервера нет публичного адреса"; exit 1; }

# Вход администратора по ключу, который указан при создании сервера.
KEYS=$(curl -sf -m 5 -H 'Metadata-Flavor: Google' http://169.254.169.254/computeMetadata/v1/instance/attributes/ssh-keys)
ADMIN=${KEYS%%:*}
if [[ "$ADMIN" =~ ^[a-z][a-z0-9_-]*$ && "$KEYS" == *:ssh-* ]] && ! id "$ADMIN" >/dev/null 2>&1; then
  useradd -m -s /bin/bash "$ADMIN"
  install -d -m 700 -o "$ADMIN" -g "$ADMIN" "/home/$ADMIN/.ssh"
  echo "$KEYS" | sed -n "s/^$ADMIN://p" > "/home/$ADMIN/.ssh/authorized_keys"
  chown "$ADMIN:$ADMIN" "/home/$ADMIN/.ssh/authorized_keys"; chmod 600 "/home/$ADMIN/.ssh/authorized_keys"
  echo "$ADMIN ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/90-family-admin
fi

# Имя сервера входит в имена пользователей, поэтому запоминается навсегда.
[ -s domain ] || echo "${DOMAIN:-${IP//./-}.sslip.io}" > domain
DOMAIN=$(cat domain)

if [ -z "${SKIP_INSTALL:-}" ]; then
  # На сервере с 1 ГБ памяти нужен запас на диске.
  if [ -z "$(swapon --show)" ] && [ ! -e /swapfile ]; then
    fallocate -l 1G /swapfile && chmod 600 /swapfile && mkswap /swapfile >/dev/null && swapon /swapfile && echo '/swapfile none swap sw 0 0' >> /etc/fstab
  fi
  export DEBIAN_FRONTEND=noninteractive
  retry apt-get update -q
  retry apt-get install -yq docker.io docker-compose-v2 openssl || exit 1
  mkdir -p /etc/docker
  echo '{"log-driver":"json-file","log-opts":{"max-size":"10m","max-file":"3"}}' > /etc/docker/daemon.json
  systemctl enable docker
  systemctl restart docker
fi

umask 077
[ -s livekit.secret ] || openssl rand -hex 32 > livekit.secret
SECRET=$(cat livekit.secret)
# Сервер не запускается без постоянного кода. Он случайный, и его никто не видит:
# родные входят только по одноразовым приглашениям.
[ -s static.code ] || openssl rand -hex 32 > static.code

cat > tuwunel.toml <<CONF
[global]
server_name = "$DOMAIN"
database_path = "/var/lib/tuwunel"
# Общего списка людей нет: полный видит только тот, кто следит за сервером,
# остальные находят друг друга по точному логину.
show_all_local_users_in_user_directory = false

[global.http]
max_request_size = "100 MiB"
ip_source = "rightmost_x_forwarded_for"

[global.http.listen]
address = "127.0.0.1"
port = 8008

[global.registration]
enable = true
token_file = "/etc/tuwunel/static.code"
displayname_suffix = ""

# Ответ со сменным входом на слабой связи теряется, и повтор через 15 секунд
# сервер счёл бы кражей: отключил бы телефон и стёр на нём переписку.
[global.authentication.refresh_token]
reuse_grace = 86400

[global.authentication.oidc]
native_auth = true

# Есть ли на сервере такой логин, узнаёт только тот, кто сам вошёл.
[global.profile]
require_auth = true

[global.federation]
enable = false

[global.livekit]
url = "wss://$DOMAIN/livekit"
api_key = "family"
api_secret = "$SECRET"

[global.well_known]
client = "https://$DOMAIN"

[[global.well_known.rtc_transports]]
type = "livekit"
url = "wss://$DOMAIN/livekit"

# Пропущен только 127.0.0.0/8: служба уведомлений стоит на этом же сервере.
[global.network.http]
ip_range_denylist = ["0.0.0.0/8", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "100.64.0.0/10", "192.0.0.0/24", "169.254.0.0/16", "192.88.99.0/24", "198.18.0.0/15", "192.0.2.0/24", "198.51.100.0/24", "203.0.113.0/24", "224.0.0.0/4", "::1/128", "::/128", "fe80::/10", "fc00::/7", "2001:db8::/32", "ff00::/8", "fec0::/10"]
CONF

cat > livekit.yaml <<CONF
port: 7880
bind_addresses: ["127.0.0.1"]
rtc:
  tcp_port: 7881
  port_range_start: 50100
  port_range_end: 50200
  use_external_ip: false
  node_ip: $IP
turn:
  enabled: true
  domain: $DOMAIN
  udp_port: 3478
  relay_range_start: 50300
  relay_range_end: 50400
room:
  auto_create: false
keys:
  family: $SECRET
webhook:
  api_key: family
  urls: ["http://127.0.0.1:8008/_tuwunel/livekit/webhook"]
CONF

cat > Caddyfile <<CONF
http://$IP {
	redir https://$DOMAIN{uri}
}
$DOMAIN {
	${CADDY_TLS:-}
	handle_path /livekit/* {
		reverse_proxy 127.0.0.1:7880
	}
	# Наружу открыты только адреса телефонов и вызов, само уведомление нет.
	handle /svoi/* {
		reverse_proxy 127.0.0.1:8090
	}
	@matrix path /_matrix/* /_tuwunel/* /_synapse/admin/v1/registration_tokens* /_synapse/admin/v1/reset_password/* /_synapse/admin/v2/users /.well-known/*
	handle @matrix {
		reverse_proxy 127.0.0.1:8008
	}
	handle {
		root * /site
		file_server
	}
}
CONF

cat > compose.yaml <<CONF
services:
  tuwunel:
    image: jevolk/tuwunel:v2.1.1
    network_mode: host
    restart: unless-stopped
    command: ["-c", "/etc/tuwunel/tuwunel.toml"]
    extra_hosts: ["$DOMAIN:127.0.0.1"]
    volumes:
      - ./data:/var/lib/tuwunel
      - ./tuwunel.toml:/etc/tuwunel/tuwunel.toml:ro
      - ./static.code:/etc/tuwunel/static.code:ro
${TEST_VOLUME:-}
  livekit:
    image: livekit/livekit-server:v1.14.1
    network_mode: host
    restart: unless-stopped
    command: ["--config", "/etc/livekit.yaml"]
    volumes:
      - ./livekit.yaml:/etc/livekit.yaml:ro
  caddy:
    image: library/caddy:2.11.9
    network_mode: host
    restart: unless-stopped
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - ./site:/site:ro
      - ./caddy:/data
CONF

mkdir -p push
cat > push.mjs <<'PUSH'
@@PUSH@@
PUSH
cat > apple-key.sh <<'KEY'
#!/bin/bash
# Принимает ключ Apple для уведомлений. Ключ остаётся только на этом сервере.
cd /opt/family || exit 1
umask 077
read -rp "Key ID (10 букв и цифр): " ID
ID=$(echo "$ID" | tr -d '[:space:]')
[[ "$ID" =~ ^[A-Z0-9]{10}$ ]] || { echo "Key ID должен состоять из 10 заглавных букв и цифр."; exit 1; }
echo "Вставьте весь текст файла AuthKey_$ID.p8 и нажмите Enter:"
TEXT=
while IFS= read -r LINE; do
  LINE=${LINE%$'\r'}
  TEXT+="$LINE\n"
  [[ "$LINE" == *"END PRIVATE KEY"* ]] && break
done
printf '%b' "$TEXT" | openssl pkey -noout 2>/dev/null || { echo "Это не похоже на ключ Apple: нужен весь текст, с первой и последней строкой."; exit 1; }
mkdir -p push
printf '{"key":"%s","keyId":"%s","team":"46V47ZSX5V"}\n' "$TEXT" "$ID" > push/apns.json
echo "Ключ принят, перезапускаю сервер."
exec bash /opt/family/setup.sh
KEY
cat > zvonki.sh <<'CALLS'
#!/bin/bash
# Показывает, каким путём шли последние звонки. Имён и адресов в выводе нет.
# Путь udp: напрямую. Путь tcp или turn: в обход, со звуком возможна задержка.
# Строки до последнего обновления сервера берутся из файла calls.log.
cd /opt/family || exit 1
all() { cat calls.log 2>/dev/null; docker compose logs --no-log-prefix -t livekit 2>&1; }
all | grep -E 'participant (active|closing)' | tail -"${1:-20}" | while read -r l; do
  echo "${l%%.*}" $(echo "$l" | grep -oE 'participant (active|closing)|"(connectionType|deviceModel|network|reason|sessionDuration)": "[^"]*"' | tr -d '"' | tr '\n' ' ')
done
echo "Предупреждений сервера звонков: $(all | grep -cE '[[:space:]](WARN|ERROR)[[:space:]]')"
CALLS
# Уведомления на iPhone включаются, когда на сервере есть ключ Apple.
if [ -s push/apns.json ]; then
  cat >> compose.yaml <<CONF
  push:
    image: library/node:24-alpine
    network_mode: host
    restart: unless-stopped
    command: ["node", "--max-old-space-size=48", "/push.mjs"]
    mem_limit: 128m
    volumes:
      - ./push.mjs:/push.mjs:ro
      - ./push:/data
CONF
fi

cat > site/index.html <<CONF
<!doctype html><html lang="ru"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Семейный мессенджер</title>
<style>body{font:18px/1.5 system-ui,sans-serif;max-width:34rem;margin:3rem auto;padding:0 1.2rem;color:#1c2321;background:#f7f6f1}code{font-size:1.05em;background:#e6e9de;padding:.2em .45em;border-radius:6px;word-break:break-all}li{margin:.6em 0}</style>
<h1>Сервер работает</h1>
<ol><li>Установите приложение «Свои»: его пришлёт Игорь.</li>
<li>Нажмите «У меня есть приглашение» и вставьте приглашение от Игоря. Оно начинается с адреса:<br><code>$DOMAIN</code></li>
<li>Сохраните ключ, который покажет приложение: он понадобится на новом телефоне.</li></ol></html>
CONF
chmod 755 site; chmod 644 site/index.html

# Docker Hub из России открывается не всегда, поэтому есть зеркала.
# Контрольная сумма гарантирует, что зеркало отдаст ту же программу.
get_image() {
  local host src
  docker image inspect "$1" >/dev/null 2>&1 && return 0
  for host in docker.io mirror.gcr.io cr.yandex/mirror; do
    src="$host/${1%%:*}@sha256:$2"
    timeout 300 docker pull -q "$src" && docker tag "$src" "$1" && return 0
  done
  return 1
}
retry get_image jevolk/tuwunel:v2.1.1 9f6c4e472b63fb0be4c81ad346c32cd596adc9a4370e7b455a7d4c481d869c42 || exit 1
retry get_image livekit/livekit-server:v1.14.1 d5156d09b1053fd51a11d4cb568031185813044ea6a93a19363705fa270b1b3c || exit 1
retry get_image library/caddy:2.11.9 ba5419d52b77fc3e52d78418342ed27f009d9d36dbae790d12a5dfbbde1b4ab7 || exit 1
if [ -s push/apns.json ]; then
  retry get_image library/node:24-alpine deb5d6677935319519001805859a80efb24b45a7e9e291f574809f3b938eba6f || exit 1
fi
# Первое приглашение одноразовое. Кто им воспользуется, тот и администратор.
if [ ! -s invite.code ]; then
  docker rm -f family-first >/dev/null 2>&1
  docker compose run -d --name family-first tuwunel -c /etc/tuwunel/tuwunel.toml --execute "token issue --once" >/dev/null
  for n in $(seq 1 60); do
    docker logs family-first 2>&1 | sed -n 's/.*registration token issued: `\([A-Za-z0-9]*\)`.*/\1/p' | head -1 > invite.code
    [ -s invite.code ] && break
    sleep 2
  done
  docker stop -t 30 family-first >/dev/null; docker rm family-first >/dev/null
  [ -s invite.code ] || { say "ОШИБКА: приглашение не создалось"; exit 1; }
fi
# Журнал звонков стирается вместе со старой программой, а по нему разбирают
# жалобы на связь: нужные строки переносим в файл.
docker compose logs --no-log-prefix -t livekit 2>/dev/null | grep -E 'participant (active|closing)|[[:space:]](WARN|ERROR)[[:space:]]' >> calls.log || true
tail -n 3000 calls.log > calls.log.new 2>/dev/null && mv calls.log.new calls.log
docker compose up -d --remove-orphans --force-recreate || { say "ОШИБКА: программы не запустились"; exit 1; }

if [ -s push/apns.json ]; then
  for n in $(seq 1 15); do
    ANSWER=$(docker compose logs push 2>/dev/null | grep -o 'КЛЮЧ APPLE.*' | tail -1)
    [ -n "$ANSWER" ] && break
    sleep 2
  done
  say "Уведомления iPhone: ${ANSWER:-Apple пока не ответила}"
fi
for n in $(seq 1 60); do
  curl -sf -m 5 ${CURL_OPTS:-} "https://$DOMAIN/_matrix/client/versions" --resolve "$DOMAIN:443:127.0.0.1" >/dev/null && { say "ГОТОВО. Первое приглашение, оно срабатывает один раз: $DOMAIN/$(cat invite.code)"; exit 0; }
  sleep 5
done
say "ОШИБКА: сервер не отвечает по https://$DOMAIN"; docker compose logs --tail 30 | tee /dev/console; exit 1
