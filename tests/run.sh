#!/bin/sh
# Тесты: разбор ссылок, сборка конфига, проверка конфига через sing-box (если установлен).
#   sh tests/run.sh
cd "$(dirname "$0")/.." || exit 1
LIB=root/usr/share/vless
# Исходники бэкенда: главный скрипт и модули lib/*.sh (функции достаём sed'ом из всех сразу).
VSRC="root/usr/bin/vless $(ls root/usr/share/vless/lib/*.sh | tr '\n' ' ')"
fail=0
ok()  { printf '  ok   %s\n' "$1"; }
bad() { printf '  FAIL %s\n' "$1"; fail=1; }

echo "== разбор ссылок"
out="$(jq -R -n -r --arg mode links -f $LIB/parse.jq < tests/links.txt)"
[ "$(printf '%s\n' "$out" | wc -l)" -eq 7 ] && ok "7 серверов из 8 строк (мусор пропущен)" || bad "ожидалось 7 серверов"
rows="$(printf '%s\n' "$out" | cut -f2)"
chk() { printf '%s\n' "$rows" | jq -e -s "$2" >/dev/null 2>&1 && ok "$1" || bad "$1"; }
chk "Reality: pbk/sid/flow"          '.[0].outbound | .flow=="xtls-rprx-vision" and .tls.reality.public_key=="AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-abcde" and .tls.reality.short_id=="ab12cd"'
chk "имя с эмодзи декодируется"      '.[0].name | endswith("Germany")'
chk "gRPC: serviceName с точками"    '.[1].outbound.transport | .type=="grpc" and .service_name=="sync.v2.ApiService"'
chk "WebSocket: host и path"         '.[2].outbound.transport | .type=="ws" and .path=="/ws" and .headers.Host=="cdn.example.com"'
chk "XHTTP помечен неподдерживаемым" '.[3].supported==false'
chk "Trojan: пароль декодирован"     '.[4].outbound.password=="pa$$word"'
chk "Shadowsocks: метод и пароль"    '.[5].outbound | .method=="aes-256-gcm" and .password=="password"'
chk "Hysteria2"                      '.[6].outbound | .type=="hysteria2" and .tls.insecure==true'
h1_out="$(printf 'hysteria://hy1host:443?auth=hy1pass&sni=hy1.example.com#Hy1\n' | jq -R -n -r --arg mode links -f $LIB/parse.jq)"
printf '%s\n' "$h1_out" | awk -F'\t' '{print $2}' | jq -e '.outbound | .type=="hysteria" and .auth_str=="hy1pass"' >/dev/null 2>&1 && ok "Hysteria 1 с auth_str" || bad "Hysteria 1"
empty_enc="$(printf 'vless://11111111-1111-1111-1111-111111111111@ex.com:443?encryption=&type=&security=tls#EmptyEnc\n' | jq -R -n -r --arg mode links -f $LIB/parse.jq)"
printf '%s\n' "$empty_enc" | awk -F'\t' '{print $2}' | jq -e '.supported==true and .outbound.type=="vless"' >/dev/null 2>&1 && ok "VLESS с пустым encryption= принимается" || bad "VLESS с пустым encryption="
vm_b64="$(printf '{"v":"2","ps":"VM","add":"vm.example.com","port":"443","id":"11111111-1111-1111-1111-111111111111","aid":"","net":"ws","tls":"tls"}' | jq -R -s -r '@base64' | tr -d '\r\n')"
vm_out="$(printf 'vmess://%s\n' "$vm_b64" | jq -R -n -r --arg mode links -f $LIB/parse.jq)"
printf '%s\n' "$vm_out" | awk -F'\t' '{print $2}' | jq -e '.supported==true and .outbound.alter_id==0' >/dev/null 2>&1 && ok "VMess с пустым aid:\"\" разбирается" || bad "VMess с пустым aid"
bad_info="$(printf 'vless://0000@:0#TrafficInfo\n' | jq -R -n -r --arg mode links -f $LIB/parse.jq)"
printf '%s\n' "$bad_info" | awk -F'\t' '{print $2}' | jq -e '.supported==false' >/dev/null 2>&1 && ok "служебная ссылка без хоста/порта помечена неподдерживаемой" || bad "служебная ссылка без хоста/порта"
h1_obfs="$(printf 'hysteria://hy1host:443?auth=hy1pass&obfs=salamander&obfs-password=opass&sni=hy1.example.com#Hy1Obfs\n' | jq -R -n -r --arg mode links -f $LIB/parse.jq)"
printf '%s\n' "$h1_obfs" | awk -F'\t' '{print $2}' | jq -e '.outbound | .type=="hysteria" and (.obfs|type=="string") and .obfs=="opass"' >/dev/null 2>&1 && ok "Hysteria 1: obfs передаётся строкой" || bad "Hysteria 1 obfs"
ss_v6_b64="$(printf 'aes-256-gcm:pass@[2001:db8::1]:8388' | jq -R -s -r '@base64' | tr -d '\r\n')"
ss_v6="$(printf 'ss://%s#SS6\n' "$ss_v6_b64" | jq -R -n -r --arg mode links -f $LIB/parse.jq)"
printf '%s\n' "$ss_v6" | awk -F'\t' '{print $2}' | jq -e '.supported==true and .outbound.server=="2001:db8::1" and .outbound.server_port==8388' >/dev/null 2>&1 && ok "Shadowsocks legacy base64 IPv6: скобки сняты" || bad "Shadowsocks legacy base64 IPv6"
hy2_json_noalpn='{"outbounds":[{"tag":"Hy2NoAlpn","protocol":"hysteria2","settings":{"servers":[{"address":"hy.example.com","port":443}]},"streamSettings":{"network":"udp","security":"tls","tlsSettings":{"serverName":"hy.example.com","alpn":""}}}]}'
printf '%s\n' "$hy2_json_noalpn" | jq -n -r --arg mode json -f $LIB/parse.jq | awk -F'\t' '{print $2}' | jq -e '.outbound.tls.alpn==["h3"]' >/dev/null 2>&1 && ok "Hysteria2 JSON с пустым alpn -> [\"h3\"]" || bad "Hysteria2 JSON пустой alpn"
bad_json_ob='{"outbounds":[{"tag":"BadPort","protocol":"vless","settings":{"vnext":[{"address":"bad.example.com","port":0,"users":[{"id":"11111111-1111-1111-1111-111111111111"}]}]}}]}'
printf '%s\n' "$bad_json_ob" | jq -n -r --arg mode json -f $LIB/parse.jq | awk -F'\t' '{print $2}' | jq -e '.supported==false and .outbound==null' >/dev/null 2>&1 && ok "Xray-JSON outbound с port=0 помечен неподдерживаемым" || bad "Xray-JSON port=0"

echo "== сборка конфига"
tmp="$(mktemp -d)"
printf '%s\n' "$out" | while IFS="$(printf '\t')" read -r k f; do
	id="$(printf '%s' "$k" | md5sum | cut -c1-8)"
	printf '{"id":"%s","source":"t",%s\n' "$id" "${f#\{}"
done | jq -s -c . > "$tmp/servers.json"
S='{"remote_dns":"1.1.1.1","bootstrap_dns":"77.88.8.8","block_quic":true,"bypass_ru":true,"direct_domains":["example.org","10.1.2.0/24"],"tun_stack":"system","mtu":1400,"log_level":"warn","auto_interval":"3m","auto_tolerance":80}'
if jq -n -L $LIB -f $LIB/build.jq --slurpfile servers "$tmp/servers.json" --argjson s "$S" --arg secret x --arg selected auto --arg logfile /tmp/vless.log > "$tmp/config.json"; then
	ok "конфиг собран"
	jq -e '.outbounds | map(select(.type=="urltest")) | .[0] | .interval=="3m" and .tolerance==80' "$tmp/config.json" >/dev/null && ok "автовыбор: urltest с интервалом и порогом" || bad "urltest"
	if command -v sing-box >/dev/null 2>&1; then
		sing-box check -c "$tmp/config.json" && ok "sing-box check: конфиг валиден" || bad "sing-box check"
	else
		echo "  --   sing-box не найден, проверка конфига пропущена"
	fi
else
	bad "сборка конфига"
fi

echo "== статистика трафика"
. "$LIB/lib/status.sh"
totals="$(jq -nc '{connections:[{label:("a"*4096),uploadTotal:1}],downloadTotal:42,uploadTotal:9000000000}' | traffic_totals)"
[ "$totals" = "9000000000 42" ] && ok "счётчики после большого списка" || bad "счётчики после большого списка"
[ -z "$(echo '{}' | traffic_totals)" ] && ok "нет счётчиков" || bad "нет счётчиков"

[ -z "$(echo '{"uploadTotal":-1,"downloadTotal":2}' | traffic_totals)" ] && ok "отрицательный счётчик отброшен" || bad "отрицательный счётчик"
[ "$(echo '{"downloadTotal":0,"uploadTotal":0}' | traffic_totals)" = "0 0" ] && ok "нулевые счётчики" || bad "нулевые счётчики"
if (
	. "$LIB/lib/lifecycle.sh"
	RUN="$tmp"
	awk 'BEGIN {for(i=0;i<34000;i++) printf "%064d\n",i}' > "$RUN/sing-box.log"
	exec 3>> "$RUN/sing-box.log"
	rotate_log
	echo after-rotation >&3
	exec 3>&-
	[ "$(wc -l < "$RUN/sing-box.log")" -eq 201 ] && [ "$(tail -n1 "$RUN/sing-box.log")" = after-rotation ]
); then ok "запись после ротации"; else bad "запись после ротации"; fi

echo "== пресеты (только выбранное)"
build() { jq -n -L $LIB -f $LIB/build.jq --slurpfile servers "$tmp/servers.json" --argjson s "$1" --arg secret x --arg selected auto --arg logfile /tmp/vless.log; }
B='"remote_dns":"1.1.1.1","bootstrap_dns":"77.88.8.8","block_quic":true,"tun_stack":"system","mtu":1400,"log_level":"warn"'
cj() { printf '%s' "$cfg" | jq -e "$2" >/dev/null 2>&1 && ok "$1" || bad "$1"; }

cfg="$(build "{$B,\"scope\":\"selected\",\"presets\":[\"telegram\",\"youtube\"],\"proxy_domains\":[\"example.net\",\"203.0.113.7\"],\"direct_domains\":[\"youtube.com\"]}")"
cj "остальное — напрямую (final=direct)"        '.route.final=="direct"'
cj "DNS по умолчанию — прямой"                  '.dns.final=="dns-direct"'
cj "YouTube и свой домен идут через прокси"     '.route.rules | any(.outbound=="proxy" and (.domain_suffix|index("googlevideo.com")) and (.domain_suffix|index("example.net")))'
cj "Telegram и свой IP — по подсетям"           '.route.rules | any(.outbound=="proxy" and (.ip_cidr|index("149.154.160.0/20")) and (.ip_cidr|index("203.0.113.7")))'
cj "DNS выбранных сайтов — через VPN"           '.dns.rules | any(.server=="dns-remote" and (.domain_suffix|index("t.me")))'
cj "QUIC режется только у выбранных"            '[.route.rules[] | select(.action=="reject")] | length>0 and all(has("domain_suffix") or has("ip_cidr") or (.inbound==["tun-in"]))'
cj "исключение пользователя раньше прокси-правил" '([.route.rules[]|.outbound=="direct" and has("domain_suffix")]|index(true)) < ([.route.rules[]|.outbound=="proxy" and has("domain_suffix")]|index(true))'
cfg="$(build "{$B,\"scope\":\"selected\",\"presets\":[\"tiktok\"]}")"
cj "TikTok домены идут через прокси"             '.route.rules | any(.outbound=="proxy" and (.domain_suffix|index("tiktok.com")))'
cj "TikTok подсети идут через прокси (ByteDance AS396986)" '.route.rules | any(.outbound=="proxy" and (.ip_cidr|index("147.160.176.0/20")))'
cj "TikTok не захватывает AWS CloudFront 143.204.0.0/16" '([.route.rules[] | (.ip_cidr // [])[]] | index("143.204.0.0/16") | not)'
cfg="$(build "{$B,\"scope\":\"selected\",\"presets\":[\"ai\"]}")"
cj "AI пресет не включает общий googleapis.com" '([.route.rules[] | (.domain_suffix // [])[]] | index("googleapis.com") | not)'
cj "AI пресет включает Antigravity домены"     '[.route.rules[] | (.domain_suffix // [])[]] | index("antigravity.google") and index("antigravity-pa.googleapis.com")'
cfg="$(build "{$B,\"scope\":\"selected\",\"presets\":[\"nope\"]}")"
cj "неизвестный пресет игнорируется"            '.route.final=="direct" and ([.route.rules[]|select(.outbound=="proxy" and (has("domain_suffix") or has("ip_cidr")))]|length)==0'
cj "в выборочном режиме tun-in и mixed-in идут через proxy" '.route.rules | any(.inbound==["tun-in","mixed-in"] and .outbound=="proxy")'
cj "в выборочном режиме QUIC в tun-in режется даже без SNI" '.route.rules | any(.inbound==["tun-in"] and .network=="udp" and .port==443 and .action=="reject")'
# Пользователь пишет «*.example.org». nft-часть снимала «*.», а sing-box-конфиг
# оставлял «*.example.org», и sing-box check падал — кнопка «Подключить» не работала.
cfg="$(build "{$B,\"scope\":\"selected\",\"proxy_domains\":[\"*.foo.org\",\".dotprefix.org\",\"example.net\",\"UpperCase.ORG\"],\"direct_domains\":[\"*.direct.org\",\".dotdirect.org\"]}")"
cj "«*.» снимается и в sing-box-конфиге"        '[.route.rules[] | (.domain_suffix // [])[]] | (index("*.foo.org")|not) and (index("foo.org")!=null)'
cj "ведущая «.» снимается и в sing-box-конфиге" '[.route.rules[] | (.domain_suffix // [])[]] | (index(".dotprefix.org")|not) and (index("dotprefix.org")!=null)'
cj "домены приводятся к нижнему регистру"         '[.route.rules[] | (.domain_suffix // [])[]] | (index("UpperCase.ORG")|not) and (index("uppercase.org")!=null)'
cj "«*.» снимается и в исключениях"             '.route.rules | any(.outbound=="direct" and (.domain_suffix|index("*.direct.org")|not) and (.domain_suffix|index("direct.org")))'
cj "ведущая «.» снимается и в исключениях"      '.route.rules | any(.outbound=="direct" and (.domain_suffix|index(".dotdirect.org")|not) and (.domain_suffix|index("dotdirect.org")))'
cfg="$(build "{\"remote_dns\":\"tls://1.1.1.1:\",\"bootstrap_dns\":\"\",\"tun_stack\":\"\",\"log_level\":\"\"}")"
cj "пустой порт в DNS и пустые строки не ломают build.jq" '.dns.servers[0].server=="1.1.1.1" and .dns.servers[2].server=="77.88.8.8" and .log.level=="warn"'
cfg="$(build "{$B,\"scope\":\"all\",\"bypass_ru\":true,\"presets\":[\"telegram\"]}")"
cj "режим «всё»: пресеты не влияют, final=proxy" '.route.final=="proxy" and .dns.final=="dns-remote" and ([.route.rules[]|select(.outbound=="proxy")]|length)==0'
cj "режим «всё, кроме РФ»: .ru напрямую"        '.route.rules | any(.outbound=="direct" and (.domain_suffix|index(".ru")))'
cfg="$(build "{$B,\"scope\":\"all\",\"bypass_ru\":true,\"direct_domains\":[\"example.org\"]}")"
cj "QUIC режется после правил «напрямую»"       '([.route.rules[]|.action=="reject"]|index(true)) > ([.route.rules[]|.outbound=="direct" and has("domain_suffix")]|index(true))'
cj "reject-правило QUIC присутствует"           '[.route.rules[]|select(.action=="reject" and .port==443)]|length==1'
cfg="$(build '{"direct_dns":"udp://dns.example.org:5353","remote_dns":"udp://1.1.1.1"}')"
cj "UDP DNS по имени" '.dns.servers[] | select(.tag=="dns-direct") | .domain_resolver=="dns-bootstrap" and .server_port==5353'
cj "UDP DNS по адресу" '.dns.servers[] | select(.tag=="dns-remote") | (has("domain_resolver")|not)'
cfg="$(build "{$B,\"remote_dns\":\"https://cloudflare-dns.com/dns-query\",\"scope\":\"all\"}")"
cj "DoH с доменным именем: domain_resolver=dns-bootstrap" '.dns.servers[] | select(.tag=="dns-remote") | .domain_resolver=="dns-bootstrap"'
cj "dns-direct не задаёт detour=direct (совместимость с sing-box 1.13+)" '.dns.servers[] | select(.tag=="dns-direct") | (has("detour") | not)'
cj "dns-bootstrap не задаёт detour=direct (совместимость с sing-box 1.13+)" '.dns.servers[] | select(.tag=="dns-bootstrap") | (has("detour") | not)'
cfg="$(build "{$B,\"scope\":\"all\"}")"
cj "удалённый DNS по IP (1.1.1.1) по умолчанию использует DoH (https/443)" '.dns.servers[] | select(.tag=="dns-remote") | .type=="https" and .server=="1.1.1.1" and .path=="/dns-query"'
cfg="$(build "{$B,\"scope\":\"all\",\"ai_selected\":\"auto\"}")"
cj "ai-proxy selector присутствует" '.outbounds | any(.tag=="ai-proxy" and .type=="selector")'
cj "Antigravity/Gemini домены идут через ai-proxy" '.route.rules | any(.outbound=="ai-proxy" and (.domain_suffix|index("generativelanguage.googleapis.com")) and (.domain_suffix|index("cloudcode-pa.googleapis.com")))'
cj "QUIC reject для AI-доменов стоит ДО правила ai-proxy (scope=all)" '([.route.rules[] | (.action=="reject" and ((.domain_suffix // []) | index("openai.com")))] | index(true)) < ([.route.rules[] | (.outbound=="ai-proxy")] | index(true))'
cfg="$(build "{$B,\"scope\":\"selected\",\"presets\":[\"ai\"],\"ai_selected\":\"auto\"}")"
cj "QUIC reject для AI-доменов стоит ДО правила ai-proxy (scope=selected)" '([.route.rules[] | (.action=="reject" and ((.domain_suffix // []) | index("openai.com")))] | index(true)) < ([.route.rules[] | (.outbound=="ai-proxy")] | index(true))'
cfg="$(build "{$B,\"scope\":\"all\",\"ai_selected\":\"auto\"}")"
cj "клиентские VPN (WireGuard/OpenVPN) идут напрямую" '.route.rules | any(.outbound=="direct" and .network=="udp" and (.port|index(51820)) and (.port|index(1194)))'

echo "== функции бэкенда"
eval "$(sed -n '/^valid_ip()/,/^}/p;/^valid_cidr()/,/^}/p;/^valid_ipv6()/,/^}/p;/^valid_domain()/,/^}/p;/^valid_route_target()/,/^}/p;/^valid_dns_server()/,/^}/p;/^cron_spec()/,/^}/p' $VSRC)"
valid_ip 192.168.1.1 && ok "valid_ip: 192.168.1.1" || bad "valid_ip: 192.168.1.1"
valid_ip 999.1.1.1 && bad "valid_ip: 999.1.1.1 отклонён" || ok "valid_ip: 999.1.1.1 отклонён"
valid_ip 1.2.3 && bad "valid_ip: 1.2.3 отклонён" || ok "valid_ip: 1.2.3 отклонён"
valid_cidr 10.0.0.0/8 && ok "valid_cidr: 10.0.0.0/8" || bad "valid_cidr: 10.0.0.0/8"
valid_cidr 10.0.0.0/33 && bad "valid_cidr: /33 отклонён" || ok "valid_cidr: /33 отклонён"
valid_cidr 10.0.0.1/ && bad "valid_cidr: пустая маска отклонена" || ok "valid_cidr: пустая маска отклонена"
valid_route_target '*.example.org' && ok "маршрут: wildcard-домен принимается" || bad "маршрут: wildcard-домен"
valid_route_target 2001:db8::/32 && ok "маршрут: корректный IPv6 CIDR принимается" || bad "маршрут: IPv6 CIDR"
valid_route_target ::ffff:192.0.2.1 && ok "маршрут: IPv4-mapped IPv6 принимается" || bad "маршрут: IPv4-mapped IPv6"
valid_route_target 2001:db8:::1 && bad "маршрут: некорректный IPv6 отклонён" || ok "маршрут: некорректный IPv6 отклонён"
valid_route_target 999.1.1.1 && bad "маршрут: IP с октетом >255 отклонён" || ok "маршрут: IP с октетом >255 отклонён"
valid_route_target 192.0.2.0/33 && bad "маршрут: CIDR /33 отклонён" || ok "маршрут: CIDR /33 отклонён"
valid_route_target example..org && bad "маршрут: пустая метка домена отклонена" || ok "маршрут: пустая метка домена отклонена"
valid_dns_server 'tls://1.1.1.1:853' && ok "valid_dns_server: tls:// с портом 853 принимается" || bad "valid_dns_server: tls://1.1.1.1:853"
valid_dns_server 'tls://1.1.1.1:99999' && bad "valid_dns_server: порт >65535 отклонён" || ok "valid_dns_server: порт >65535 отклонён"
valid_dns_server 'tls://1.1.1.1:abc' && bad "valid_dns_server: нечисловой порт отклонён" || ok "valid_dns_server: нечисловой порт отклонён"
[ "$(cron_spec 6)" = "17 */6 * * *" ] && ok "cron: каждые 6 часов" || bad "cron: каждые 6 часов"
[ "$(cron_spec 72)" = "17 4 */3 * *" ] && ok "cron: раз в 3 дня" || bad "cron: раз в 3 дня"
[ "$(cron_spec 168)" = "17 4 */7 * *" ] && ok "cron: раз в неделю" || bad "cron: раз в неделю"

echo "== прямой пинг (ping_one_direct)"
eval "$(sed -n '/^ping_one_direct()/,/^}/p' $VSRC)"
pdir="$(mktemp -d)"
# Заглушка curl: поведение задаётся переменными FAKE_OUT и FAKE_RC (вывод -w и код выхода).
cat > "$pdir/curl" <<'FAKE'
#!/bin/sh
printf '%s' "$FAKE_OUT"
exit "${FAKE_RC:-0}"
FAKE
chmod +x "$pdir/curl"
pp() { ( PATH="$pdir:$PATH"; FAKE_OUT="$1"; FAKE_RC="$2"; export FAKE_OUT FAKE_RC; ping_one_direct "${3:-example.com}" "${4:-443}" ); }
[ "$(pp '404 0.045000 0.120000' 0)" = "45" ]   && ok "пинг: ответ 404 (маскировка Reality) — сервер жив" || bad "пинг: ответ 404 (маскировка Reality)"
[ "$(pp '000 0.050000 0.130000' 52)" = "50" ]  && ok "пинг: пустой ответ после TLS (curl 52) — сервер жив" || bad "пинг: пустой ответ после TLS (curl 52)"
[ "$(pp '000 0.050000 0.130000' 56)" = "50" ]  && ok "пинг: обрыв после TLS (curl 56) — сервер жив" || bad "пинг: обрыв после TLS (curl 56)"
[ -z "$(pp '000 0.050000 0.000000' 35)" ]      && ok "пинг: сброс до конца TLS (DPI) — недоступен" || bad "пинг: сброс до конца TLS (DPI)"
[ -z "$(pp '000 0.000000 0.000000' 28)" ]      && ok "пинг: нет TCP connect — недоступен" || bad "пинг: нет TCP connect"
[ -z "$(pp '000 0.040000 0.000000' 52 example.com 80)" ] && ok "пинг: порт 80 без HTTP-ответа — недоступен" || bad "пинг: порт 80 без HTTP-ответа"
[ "$(pp '200 0.012000 0.000000' 0 example.com 80)" = "12" ] && ok "пинг: порт 80, ответ 200" || bad "пинг: порт 80, ответ 200"
[ -z "$(pp '' 7)" ]                            && ok "пинг: curl ничего не вывел — недоступен" || bad "пинг: curl ничего не вывел"
# IPv6-адрес должен попасть в URL в квадратных скобках
cat > "$pdir/curl" <<'FAKE'
#!/bin/sh
for a in "$@"; do last="$a"; done
printf '%s' "$last" > "$FAKE_URLFILE"
printf '200 0.010000 0.020000'
FAKE
( PATH="$pdir:$PATH"; FAKE_URLFILE="$pdir/url"; export FAKE_URLFILE; ping_one_direct 2001:db8::1 8443 >/dev/null )
[ "$(cat "$pdir/url")" = "https://[2001:db8::1]:8443" ] && ok "пинг: IPv6 в URL в скобках" || bad "пинг: IPv6 в URL в скобках"
rm -rf "$pdir"

rm -rf "$tmp"

echo
sh tests/backend.sh || fail=1
echo
sh tests/discord.sh || fail=1
echo
sh tests/fetchcore.sh || fail=1
echo
sh tests/modules.sh || fail=1
echo
sh tests/mock-drift.sh || fail=1
echo
[ $fail -eq 0 ] && echo "ВСЕ ТЕСТЫ ПРОЙДЕНЫ" || echo "ЕСТЬ ОШИБКИ"
exit $fail
