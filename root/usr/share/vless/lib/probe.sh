# shellcheck shell=sh disable=SC2154
# vless / probe.sh — диагностика: check, ping, ping-direct.
# Подключается из /usr/bin/vless (общие переменные и функции живут там и в других модулях); отдельно не запускается.

# ---------------------------------------------------------------- диагностика

# Шум при штатном отключении. sing-box пишет обрыв загрузки на уровне ERROR,
# хотя соединение закрыл сам пользователь кнопкой «Отключить». Такие строки
# не должны показываться как «Ошибка подключения».
log_noise() {
	grep -viE 'connection download closed|ClientConn\.Close|force closed|context canceled|use of closed network connection|operation was canceled'
}

ip_lookup() { # через локальный proxy sing-box
	local u r why=""
	for u in "https://ipwho.is/" "https://api.ip.sb/geoip" "https://api.myip.com"; do
		r="$(curl -s -m 7 -x "socks5h://127.0.0.1:$MIXED_PORT" "$u" 2>/dev/null)" || { why="$why ${u#https://}:недоступен"; continue; }
		printf '%s\n' "$r" | jq -e '.ip' >/dev/null 2>&1 || { why="$why ${u#https://}:нет поля ip"; continue; }
		[ -n "$why" ] && logger -t vless "ip: ответил ${u#https://} ($why)" 2>/dev/null
		printf '%s\n' "$r" | jq -c '{ip:.ip, country:(.country // ""), code:((.country_code // .cc // "")|ascii_upcase)}'
		return 0
	done
	logger -t vless "ip: не удалось определить адрес ($why)" 2>/dev/null
	return 1
}

cmd_check() {
	local r d ipj
	is_ready || { jq -n -c '{ok:false,error:"VPN не запущен"}'; return 0; }
	# T должен быть больше timeout в URL (7с), иначе curl обрубит запрос раньше sing-box
	r="$(T=12 api GET '/proxies/proxy/delay?url=https%3A%2F%2Fwww.gstatic.com%2Fgenerate_204&timeout=7000')"
	d="$(printf '%s\n' "$r" | jq -r '.delay // empty' 2>/dev/null)"
	if [ -z "$d" ]; then
		jq -n -c --arg m "$(printf '%s\n' "$r" | jq -r '.message // "нет ответа"' 2>/dev/null)" '{ok:false,error:("Сервер не отвечает: "+$m)}'
		return 0
	fi
	ipj="$(ip_lookup)"
	[ -n "$ipj" ] && echo "$ipj" > "$RUN/ip.json"
	jq -n -c --argjson d "$d" --argjson ip "${ipj:-null}" '{ok:true,delay:$d,ip:$ip}'
}

PING_URL="https%3A%2F%2Fwww.gstatic.com%2Fgenerate_204"

# Задержки всех серверов: по одному запросу /proxies/s-<id>/delay на сервер, параллельно.
# Раньше использовался /group/auto/delay — такого эндпоинта в Clash API sing-box 1.12+
# просто нет (маршруты /configs, /proxies, /rules, /connections, /dns, /profile, /cache,
# /providers, /script, /ui), поэтому «Пинг всех» при подключённом VPN всегда заканчивался
# ошибкой и цифры не появлялись. Меряем сами, ограничивая число одновременных запросов,
# чтобы роутер не захлебнулся.
ping_all_servers() { # -> {"id":мс,…}
	local ids id d p n=0 pids="" dir="$RUN/delay.$$" f
	rm -rf "$dir"; mkdir -p "$dir"
	ids="$(jq -r '.[] | select(.supported==true and .outbound!=null) | .id' "$SERVERS" 2>/dev/null | tr -d '\r')"
	if [ -z "$ids" ]; then echo '{}'; return 0; fi
	for id in $ids; do
		(
			d="$(T=8 api GET "/proxies/s-$id/delay?url=$PING_URL&timeout=5000" 2>/dev/null |
				jq -r 'if (.delay|type)=="number" then .delay else empty end' 2>/dev/null)"
			[ -n "$d" ] && printf '%s' "$d" > "$dir/$id"
		) &
		pids="$pids $!"; n=$((n + 1))
		if [ "$n" -ge 8 ]; then
			for p in $pids; do wait "$p" 2>/dev/null; done
			pids=""; n=0
		fi
	done
	for p in $pids; do wait "$p" 2>/dev/null; done
	for f in "$dir"/*; do
		[ -f "$f" ] || continue
		printf '%s\t%s\n' "${f##*/}" "$(cat "$f" 2>/dev/null)"
	done | jq -R -s -c 'split("\n") | map(select(length > 0) | split("\t"))
		| map({ key: .[0], value: (.[1] | tonumber?) }) | map(select(.value != null)) | from_entries' 2>/dev/null
	rm -rf "$dir"
}

cmd_ping() { # ping [ID] — без ID меряет все серверы, с ID — только один (через VPN, точнее)
	local r id="$1" d
	is_ready || { jq -n -c '{ok:false,error:"VPN не подключён — используйте кнопку «Пинг всех» для прямого измерения"}'; return 0; }
	[ -s "$RUN/delays.json" ] || echo '{}' > "$RUN/delays.json"
	if [ -n "$id" ]; then
		echo "$id" | grep -qE '^[0-9a-f]{8}$' || { json_err "Некорректный id"; return 0; }
		r="$(T=12 api GET "/proxies/s-$id/delay?url=$PING_URL&timeout=8000")"
		d="$(printf '%s\n' "$r" | jq -r 'if (.delay|type)=="number" then .delay else empty end' 2>/dev/null)"
		if [ -n "$d" ]; then
			jq -c --arg id "$id" --argjson d "$d" '. + {($id):$d}' "$RUN/delays.json" > "$RUN/delays.tmp" && mv "$RUN/delays.tmp" "$RUN/delays.json"
			jq -n -c --slurpfile all "$RUN/delays.json" --argjson d "$d" '{ok:true,ms:$d,delays:$all[0]}'
		else
			jq -c --arg id "$id" 'del(.[$id])' "$RUN/delays.json" > "$RUN/delays.tmp" && mv "$RUN/delays.tmp" "$RUN/delays.json"
			jq -n -c --slurpfile all "$RUN/delays.json" '{ok:false,error:"Сервер не ответил за 8 секунд",delays:$all[0]}'
		fi
		return 0
	fi
	r="$(ping_all_servers)"
	printf '%s' "$r" | jq -e 'type=="object"' >/dev/null 2>&1 || r='{}'
	atomic_text "$RUN/delays.json" "$r"
	# Если не ответил ни один сервер — это честная неудача, а не «обновилось»
	jq -n -c --slurpfile d "$RUN/delays.json" \
		'($d[0] | length) as $n
		 | if $n == 0 then {ok:false,error:"Ни один сервер не ответил",delays:{}}
		   else {ok:true,delays:$d[0],count:$n} end'
}

# ping_direct [ID] — прямой пинг до сервера без VPN
# Меряет время установления TCP-соединения до server:port — хороший прокси для «как далеко сервер».
# curl печатает %{time_connect} даже при неудаче, поэтому код возврата проверяется явно:
# иначе недоступный сервер получал бы правдоподобный «пинг».
ping_one_direct() { # ping_one_direct HOST PORT [PROTO] [SEC] -> мс (время RTT) или ""
	local host="$1" port="$2" proto="$3" sec="$4" out rc code tc ta u url
	# Для UDP-протоколов (Hysteria2, WireGuard) прямой пинг замеряется через ICMP к хосту
	if [ "$proto" = "hysteria2" ] || [ "$proto" = "hy2" ] || [ "$proto" = "wireguard" ]; then
		local p_out
		case "$host" in
			*:*) p_out="$(ping6 -c 1 -W 2 "$host" 2>/dev/null || ping -6 -c 1 -W 2 "$host" 2>/dev/null || ping -6 -c 1 -w 2 "$host" 2>/dev/null)" ;;
			*)   p_out="$(ping -c 1 -W 2 "$host" 2>/dev/null || ping -c 1 -w 2 "$host" 2>/dev/null)" ;;
		esac
		echo "$p_out" | awk -F'/' '/rtt|round-trip/{printf "%d", $5; exit}' | grep -E '^[0-9]+$' && return 0
		echo "$p_out" | sed -n 's/.*time=\([0-9.]*\).*/\1/p' | head -n1 | awk '{printf "%d", $1}' | grep -E '^[0-9]+$' && return 0
		return 0
	fi
	# IPv6-адрес в URL должен быть в квадратных скобках
	u="$host"
	case "$host" in *:*) u="[$host]" ;; esac
	# Для чистого Shadowsocks без TLS (sec=none) подключаемся по http, чтобы не ждать TLS handshake
	if [ "$proto" = "ss" ] && [ "$sec" = "none" ]; then
		url="http://$u:$port"
	else
		case "$port" in
			80) url="http://$u" ;;
			*)  url="https://$u:$port" ;;
		esac
	fi
	# -k: у Reality отдаётся сертификат сайта-маскировки, он не совпадает с адресом сервера.
	# Код выхода curl не отбрасывает результат: сервер VLESS/Trojan без fallback закрывает
	# соединение на HTTP-запрос (curl 52/56), хотя TCP и TLS уже прошли — он живой.
	# Недоступным считаем сервер, у которого не было TCP connect, а для https — и тот,
	# что сбросил соединение ещё до конца TLS-рукопожатия (так выглядит блокировка DPI).
	out="$(curl --noproxy '*' -k -so /dev/null -m 6 -w '%{http_code} %{time_connect} %{time_appconnect}' "$url" 2>/dev/null)"; rc=$?
	set -- $out
	code="$1"; tc="$2"; ta="$3"
	printf '%s' "$tc" | grep -qE '^[0-9]+\.[0-9]+$' || return 0
	awk -v t="$tc" 'BEGIN{exit !(t>0)}' || return 0
	# Для Shadowsocks без TLS достаточно успешного TCP connect
	if [ "$proto" = "ss" ] && [ "$sec" = "none" ]; then
		case "$rc" in 0|52|56) awk -v t="$tc" 'BEGIN{printf "%d", t*1000}'; return 0 ;; *) return 0 ;; esac
	fi
	case "$code" in
		[1-5][0-9][0-9]) ;;
		*)
			# ответа нет: годится только «закрыл после рукопожатия» (52/56) на https
			[ "$port" != 80 ] || return 0
			case "$rc" in 52|56) ;; *) return 0 ;; esac
			printf '%s' "$ta" | grep -qE '^[0-9]+\.[0-9]+$' || return 0
			awk -v t="$ta" 'BEGIN{exit !(t>0)}' || return 0
			;;
	esac
	awk -v t="$tc" 'BEGIN{printf "%d", t*1000}'
}

cmd_ping_direct() { # ping_direct [ID] — прямой пинг без VPN
	local id="$1" d
	[ -s "$RUN/delays.json" ] || echo '{}' > "$RUN/delays.json"
	if [ -n "$id" ]; then
		echo "$id" | grep -qE '^[0-9a-f]{8}$' || { json_err "Некорректный id"; return 0; }
		d="$(jq -r --arg id "$id" '.[]|select(.id==$id)|[.server,(.port|tostring),(.proto // ""),(.sec // "")]|@tsv' "$SERVERS" 2>/dev/null)"
		[ -n "$d" ] || { json_err "Сервер не найден"; return 0; }
		local host port proto sec ms
		host="$(printf '%s' "$d" | cut -f1)"
		port="$(printf '%s' "$d" | cut -f2)"
		proto="$(printf '%s' "$d" | cut -f3)"
		sec="$(printf '%s' "$d" | cut -f4)"
		ms="$(ping_one_direct "$host" "$port" "$proto" "$sec")"
		if [ -n "$ms" ]; then
			jq -c --arg id "$id" --argjson d "$ms" '. + {($id):$d}' "$RUN/delays.json" > "$RUN/delays.tmp" && mv "$RUN/delays.tmp" "$RUN/delays.json"
			jq -n -c --slurpfile all "$RUN/delays.json" --argjson d "$ms" '{ok:true,ms:$d,delays:$all[0],direct:true}'
		else
			jq -c --arg id "$id" 'del(.[$id])' "$RUN/delays.json" > "$RUN/delays.tmp" && mv "$RUN/delays.tmp" "$RUN/delays.json"
			jq -n -c --slurpfile all "$RUN/delays.json" '{ok:false,error:"Сервер не ответил (возможно, недоступен напрямую)",delays:$all[0]}'
		fi
		return 0
	fi
	# параллельный пинг всех серверов (через файлы: <(...) не работает в sh)
	jq -r '.[]|[.id,.server,(.port|tostring),(.proto // ""),(.sec // "")]|@tsv' "$SERVERS" 2>/dev/null | tr -d '\r' > "$RUN/pingtab"
	local result="{}" n=0 p
	pids=""
	while IFS="$TAB" read -r id host port proto sec; do
		[ -n "$id" ] && [ -n "$host" ] && [ -n "$port" ] || continue
		( ms="$(ping_one_direct "$host" "$port" "$proto" "$sec")"; printf '%s\t%s\n' "$id" "${ms:-FAIL}" > "$RUN/pingd.$id" ) &
		pids="$pids $!"
		join_jobs
	done < "$RUN/pingtab"
	rm -f "$RUN/pingtab"
	join_all
	cat "$RUN"/pingd.* 2>/dev/null > "$RUN/pingres"
	local result
	result="$(awk -F'\t' '$2 != "FAIL" && $2 != "" { printf "%s\t%s\n", $1, $2 }' "$RUN/pingres" 2>/dev/null | \
		jq -R -s -c 'split("\n") | map(select(length > 0) | split("\t")) | map({ (.[0]): (.[1] | tonumber) }) | add // {}')"
	rm -f "$RUN/pingres"
	rm -f "$RUN"/pingd.*
	[ -n "$result" ] || result="{}"
	atomic_text "$RUN/delays.json" "$result"
	# Как и в cmd_ping: если не ответил никто — это честная неудача, а не «обновилось».
	n="$(printf '%s' "$result" | jq -r 'length')"
	jq -n -c --slurpfile d "$RUN/delays.json" --argjson n "$n" \
		'(if $n == 0 then {ok:false,error:"Ни один сервер не ответил напрямую (проверьте подключение к интернету)"}
		  else {ok:true,delays:$d[0],count:$n} end) + {direct:true}'
}

# probe_deep_check TARGET OUTBOUND IS_AI -> JSON object
# Реальная глубокая проверка: отправляет фактический HTTP-запрос через туннель,
# проверяет доступность сервиса (Gemini, Antigravity) и подтверждает гео-локацию не из РФ.
probe_deep_check() {
	local target="$1" ob="$2" is_ai="$3"
	local proxy_arg="" curl_m=6
	if is_ready && [ "$ob" != "direct" ]; then
		proxy_arg="-x socks5h://127.0.0.1:$MIXED_PORT"
	fi

	local t_code=0 t_time="0" t_status="error" t_ms=0 t_url="$target"
	case "$target" in *:*) t_url="[$target]" ;; esac
	local t_probe
	t_probe="$(curl -sI -m "$curl_m" $proxy_arg -w '%{http_code} %{time_total}' -o /dev/null "https://$t_url" 2>/dev/null || true)"
	if [ -n "$t_probe" ]; then
		t_code="$(printf '%s' "$t_probe" | awk '{print $1}' | tr -cd '0-9')"
		t_time="$(printf '%s' "$t_probe" | awk '{print $2}')"
		t_ms="$(awk -v t="${t_time:-0}" 'BEGIN { printf "%d", (t * 1000) }' 2>/dev/null | tr -cd '0-9')"
		[ "${t_code:-0}" -gt 0 ] 2>/dev/null && t_status="ok"
	fi
	t_code="${t_code:-0}"
	t_ms="${t_ms:-0}"

	local gemini_ok=false gemini_loc="" gemini_code=0
	local ag_ok=false ag_code=0
	local exit_ip="" exit_country="" exit_code="" is_not_ru=null

	if [ "$is_ai" = "true" ] || [ "$target" = "gemini.google.com" ] || [ "$target" = "daily-cloudcode-pa.googleapis.com" ] || [ "$target" = "aicode.googleapis.com" ] || [ "$target" = "antigravity.google" ] || [ "$target" = "antigravity-pa.googleapis.com" ]; then
		# 1. Проверка Gemini Web: Google возвращает код региона (co.uk, de, us vs ru)
		local g_html
		g_html="$(curl -s -m 5 $proxy_arg "https://gemini.google.com" 2>/dev/null || true)"
		if [ -n "$g_html" ]; then
			gemini_code=200
			gemini_loc="$(printf '%s' "$g_html" | sed -n 's/.*this\.gbar_={CONFIG:\[\[\[[0-9]*,"[^"]*","[^"]*","\([^"]*\)".*/\1/p' | head -n 1)"
			if [ -n "$gemini_loc" ] && [ "$gemini_loc" != "ru" ]; then
				gemini_ok=true
			elif [ "$gemini_loc" = "ru" ]; then
				is_not_ru=false
			fi
		fi

		# 2. Проверка Antigravity / Cloud Code API
		local ag_out
		ag_out="$(curl -sI -m 5 $proxy_arg "https://daily-cloudcode-pa.googleapis.com" 2>/dev/null || true)"
		if [ -n "$ag_out" ]; then
			ag_code="$(printf '%s' "$ag_out" | awk '/HTTP\// {print $2}' | head -n 1 | tr -cd '0-9')"
			ag_code="${ag_code:-0}"
			if [ "$ag_code" = "404" ] || [ "$ag_code" = "200" ] || [ "$ag_code" = "401" ]; then
				ag_ok=true
			fi
		fi

		# 3. Выходной IP адрес через туннель
		exit_ip="$(curl -s -m 4 $proxy_arg "https://api.ipify.org" 2>/dev/null | grep -E '^[0-9.]+$' || true)"
		if [ -n "$exit_ip" ]; then
			local geo_res
			geo_res="$(curl -s -m 3 "https://ipwho.is/$exit_ip" 2>/dev/null || true)"
			if [ -z "$geo_res" ] || ! printf '%s' "$geo_res" | jq -e '.country_code // .countryCode' >/dev/null 2>&1; then
				geo_res="$(curl -s -m 3 "http://ip-api.com/json/$exit_ip" 2>/dev/null || true)"
			fi
			if [ -n "$geo_res" ]; then
				exit_country="$(printf '%s' "$geo_res" | jq -r '.country // empty' 2>/dev/null)"
				exit_code="$(printf '%s' "$geo_res" | jq -r '.country_code // .countryCode // empty' 2>/dev/null | tr 'a-z' 'A-Z')"
				if [ "$exit_code" = "RU" ]; then
					is_not_ru=false
				elif [ -n "$exit_code" ] && [ "$is_not_ru" != "false" ]; then
					is_not_ru=true
				fi
			fi
		fi
		if [ "$gemini_ok" = "true" ] && [ "$is_not_ru" = "null" ]; then
			is_not_ru=true
		fi
	fi

	jq -n -c \
		--arg status "$t_status" \
		--argjson http_code "${t_code:-0}" \
		--argjson latency_ms "${t_ms:-0}" \
		--arg is_ai "$is_ai" \
		--argjson gemini_ok "$gemini_ok" \
		--arg gemini_loc "$gemini_loc" \
		--argjson gemini_code "$gemini_code" \
		--argjson ag_ok "$ag_ok" \
		--argjson ag_code "$ag_code" \
		--arg exit_ip "$exit_ip" \
		--arg exit_country "$exit_country" \
		--arg exit_code "$exit_code" \
		--argjson is_not_ru "$is_not_ru" \
		'{
			status: $status,
			http_code: $http_code,
			latency_ms: $latency_ms,
			is_ai: ($is_ai == "true"),
			gemini_ok: $gemini_ok,
			gemini_loc: $gemini_loc,
			gemini_code: $gemini_code,
			antigravity_ok: $ag_ok,
			antigravity_code: $ag_code,
			exit_ip: (if $exit_ip != "" then $exit_ip else null end),
			exit_country: (if $exit_country != "" then $exit_country else null end),
			exit_code: (if $exit_code != "" then $exit_code else null end),
			is_not_ru: $is_not_ru
		}'
}

cmd_test_route() { # test-route TARGET
	local raw="$1" target
	raw="$(printf '%s' "$raw" | tr -d '\r\n')"
	[ -n "$raw" ] || { json_err "Укажите домен или адрес для проверки"; return 0; }
	# Убираем схему, путь, порт (сохраняя IPv6), пробелы
	target="$(printf '%s' "$raw" | sed -E 's#^[a-zA-Z0-9+.-]+://##; s#/.*##; s#^\[([^]]+)\](:[0-9]+)?$#\1#; s#^([^:]+):[0-9]+$#\1#' | tr -d ' \t' | tr 'A-Z' 'a-z')"
	[ -n "$target" ] || { json_err "Некорректный адрес для проверки"; return 0; }

	# Алиасы популярных сервисов для быстрого ввода
	case "$target" in
		gemini) target="gemini.google.com" ;;
		antigravity|agy) target="daily-cloudcode-pa.googleapis.com" ;;
		chatgpt|openai) target="api.openai.com" ;;
		claude|anthropic) target="claude.ai" ;;
		discord) target="discord.com" ;;
		youtube) target="googlevideo.com" ;;
		tiktok) target="tiktok.com" ;;
	esac
	valid_route_target "$target" || { json_err "Некорректный домен или IP-адрес"; return 0; }

	local s servers delays act="off"
	s="$(effective_settings 2>/dev/null)" || s="{}"
	servers="$(cat "$SERVERS" 2>/dev/null)" || servers="[]"
	delays="$(cat "$RUN/delays.json" 2>/dev/null)" || delays="{}"
	act="$(discord_active 2>/dev/null || echo off)"

	local route_info
	route_info="$(jq -n -c -L "$LIB" \
		--arg target "$target" \
		--argjson s "$s" \
		--argjson servers "$servers" \
		--argjson delays "$delays" \
		--arg act "$act" '
		include "presets";

		def isdigits: length > 0 and (explode | all(. >= 48 and . <= 57));
		def ipv4_num:
			(split(".")) as $p
			| if ($p | length) == 4 and ($p | all(isdigits)) then
				(($p[0] | tonumber) * 16777216) + (($p[1] | tonumber) * 65536) + (($p[2] | tonumber) * 256) + ($p[3] | tonumber)
			  else null end;
		def match_cidr($t_num; $item):
			($item | split("/")) as $parts
			| ($parts[0] | ipv4_num) as $net_num
			| (if ($parts | length) > 1 and ($parts[1] | isdigits) then ($parts[1] | tonumber) else 32 end) as $pref
			| if $net_num == null then false
			  elif $pref <= 0 then true
			  elif $pref >= 32 then $t_num == $net_num
			  else
				(reduce range(0; 32 - $pref) as $_ (1; . * 2)) as $step
				| (($t_num / $step) | floor) == (($net_num / $step) | floor)
			  end;

		def match_domain($t; $list):
			($list // []) | any(
				. as $item
				| ($item | tostring | ascii_downcase | ltrimstr("*.") | ltrimstr(".")) as $c
				| ($c != "" and ($t == $c or ($t | endswith("." + $c))))
			);

		def match_ip($t; $list):
			($t | split("/")[0]) as $t_base
			| ($t_base | ipv4_num) as $t_num
			| ($list // []) | any(
				. as $item
				| ($item | split("/")[0]) as $base
				| if $t_num != null then ($t == $item or match_cidr($t_num; $item))
				  else ($t == $item or $t_base == $base) end
			);

		def is_priv_ip($t):
			($t | startswith("10.")) or
			($t | startswith("192.168.")) or
			($t | startswith("127.")) or
			($t == "::1") or
			($t | startswith("172.16.")) or ($t | startswith("172.17.")) or ($t | startswith("172.18.")) or
			($t | startswith("172.19.")) or ($t | startswith("172.20.")) or ($t | startswith("172.21.")) or
			($t | startswith("172.22.")) or ($t | startswith("172.23.")) or ($t | startswith("172.24.")) or
			($t | startswith("172.25.")) or ($t | startswith("172.26.")) or ($t | startswith("172.27.")) or
			($t | startswith("172.28.")) or ($t | startswith("172.29.")) or ($t | startswith("172.30.")) or
			($t | startswith("172.31."));

		presets as $PS
		| ($PS.ai.domains // []) as $ai_doms
		| ($PS.discord.domains // []) as $dc_doms
		| ($PS.discord.cidrs // []) as $dc_cidrs
		| ($s.direct_domains // []) as $dd
		| ($s.proxy_domains // []) as $pd
		| ($s.presets // []) as $user_presets
		| ($s.scope // "all") as $scope
		| ($s.ai_selected // "same") as $ai_sel
		| ($s.selected // "auto") as $main_sel
		| (($s.discord_mode // "off") != "off") as $dc_on

		| if is_priv_ip($target) then
			{ route: "direct", label: "Напрямую (LAN)", rule: "Локальная сеть (частный IP-адрес)", outbound: "direct", server: null }
		  elif match_domain($target; $dd) or match_ip($target; $dd) then
			{ route: "direct", label: "Напрямую", rule: "Свои исключения (всегда напрямую)", outbound: "direct", server: null }
		  elif match_domain($target; $dc_doms) or match_ip($target; $dc_cidrs) then
			if $dc_on and $act == "zapret" then
				{ route: "zapret", label: "Zapret (nfqws)", rule: "Discord через zapret (прямой обход DPI без VPN)", outbound: "direct", server: null }
			elif $dc_on and ($act == "vpn" or ($s.discord_mode // "off") == "vpn") then
				{ route: "proxy", label: "Основной VPN", rule: "Discord через VPN (запасной путь)", outbound: "proxy" }
			elif $scope == "selected" and ($user_presets | index("discord")) == null and (match_domain($target; $pd) | not) and (match_ip($target; $pd) | not) then
				{ route: "direct", label: "Напрямую", rule: "Режим «Только выбранные»: Discord не отмечен", outbound: "direct", server: null }
			elif $scope == "selected" and ($user_presets | index("discord")) == null then
				{ route: "proxy", label: "Основной VPN", rule: "Свои сайты через VPN", outbound: "proxy" }
			elif $scope == "selected" then
				{ route: "proxy", label: "Основной VPN", rule: "Discord через VPN (пресет)", outbound: "proxy" }
			elif $s.bypass_ru == true and (match_domain($target; ru_suffixes) or ($target | endswith(".ru")) or ($target | endswith(".su")) or ($target | endswith(".xn--p1ai"))) then
				{ route: "direct", label: "Напрямую", rule: "Российский сервис (.ru / РФ) мимо VPN", outbound: "direct", server: null }
			else
				{ route: "proxy", label: "Основной VPN", rule: "Основной маршрут VPN (весь трафик)", outbound: "proxy" }
			end
		  elif match_domain($target; $ai_doms) then
			if $ai_sel != "same" then
				{ route: "ai-proxy", label: "Выделенный сервер для ИИ", rule: "Пресет: ИИ и нейросети (отдельный сервер)", outbound: "ai-proxy", is_ai: true }
			elif $scope == "selected" and ($user_presets | index("ai")) == null and (match_domain($target; $pd) | not) then
				{ route: "direct", label: "Напрямую", rule: "Режим «Только выбранные»: сервис ИИ не отмечен", outbound: "direct", server: null, is_ai: true }
			elif $scope == "selected" and ($user_presets | index("ai")) == null then
				{ route: "proxy", label: "Основной VPN", rule: "Свои сайты через VPN", outbound: "proxy", is_ai: true }
			else
				{ route: "proxy", label: "Основной VPN", rule: "Пресет: ИИ и нейросети (через основной VPN)", outbound: "proxy", is_ai: true }
			end
		  elif $scope == "selected" then
			( [ $user_presets[] as $k | { key: $k, hit: (match_domain($target; ($PS[$k].domains // [])) or match_ip($target; ($PS[$k].cidrs // []))) } ]
			  | map(select(.hit == true)) | .[0].key ) as $matched_preset
			| if $matched_preset != null then
				{ route: "proxy", label: "Основной VPN", rule: ("Пресет: " + $matched_preset), outbound: "proxy" }
			  elif match_domain($target; $pd) or match_ip($target; $pd) then
				{ route: "proxy", label: "Основной VPN", rule: "Свои сайты через VPN", outbound: "proxy" }
			  else
				{ route: "direct", label: "Напрямую", rule: "Режим «Только выбранные»: сайт не в списке", outbound: "direct", server: null }
			  end
		  elif $s.bypass_ru == true and (match_domain($target; ru_suffixes) or ($target | endswith(".ru")) or ($target | endswith(".su")) or ($target | endswith(".рф")) or ($target | endswith(".xn--p1ai"))) then
			{ route: "direct", label: "Напрямую", rule: "Российский сервис (.ru / РФ) мимо VPN", outbound: "direct", server: null }
		  else
			{ route: "proxy", label: "Основной VPN", rule: "Основной маршрут VPN (весь трафик)", outbound: "proxy" }
		  end
		| . as $r
		| if $r.outbound == "ai-proxy" or $r.outbound == "proxy" then
			(if $r.outbound == "ai-proxy" then $ai_sel else $main_sel end) as $wanted
			| ($servers | map(select(.supported == true and .outbound != null))) as $sup
			| (if $wanted != "auto" and $wanted != "same" then
				($sup | map(select(.id == $wanted)) | .[0])
			   else
				($sup | sort_by(($delays[.id] // 999999)) | .[0])
			   end) as $srv
			| $r + {
				target: $target,
				server: (if $srv then { id: $srv.id, name: $srv.name, host: $srv.server, port: ($srv.port // $srv.server_port // 443), proto: ($srv.proto // "vless"), sec: ($srv.sec // "none") } else null end),
				is_auto: ($wanted == "auto")
			  }
		  else
			$r + { target: $target }
		  end
	')"

	[ -n "$route_info" ] || { json_err "Ошибка анализа маршрута"; return 0; }

	local ob srv_host srv_port srv_proto srv_sec ms="" id=""
	ob="$(printf '%s' "$route_info" | jq -r '.outbound // "direct"')"

	if [ "$ob" = "ai-proxy" ] || [ "$ob" = "proxy" ]; then
		srv_host="$(printf '%s' "$route_info" | jq -r '.server.host // empty')"
		srv_port="$(printf '%s' "$route_info" | jq -r '.server.port // 443')"
		srv_proto="$(printf '%s' "$route_info" | jq -r '.server.proto // "vless"')"
		srv_sec="$(printf '%s' "$route_info" | jq -r '.server.sec // "none"')"
		id="$(printf '%s' "$route_info" | jq -r '.server.id // empty')"

		if is_ready && [ -n "$id" ]; then
			local r delay_val
			r="$(T=5 api GET "/proxies/s-$id/delay?url=$PING_URL&timeout=4000" 2>/dev/null)"
			delay_val="$(printf '%s' "$r" | jq -r '.delay // empty' 2>/dev/null)"
			[ -n "$delay_val" ] && ms="$delay_val"
		fi
		[ -n "$ms" ] || [ -z "$srv_host" ] || ms="$(ping_one_direct "$srv_host" "$srv_port" "$srv_proto" "$srv_sec" 2>/dev/null)"
	else
		case "$target" in
			*/*) ;;
			*)
				ms="$(ping_one_direct "$target" 443 tcp tls 2>/dev/null)"
				[ -n "$ms" ] || ms="$(ping_one_direct "$target" 80 tcp none 2>/dev/null)"
				;;
		esac
	fi

	local vpn_on=false
	is_running && vpn_on=true

	local deep_info="null"
	if [ "$vpn_on" = "true" ] && is_ready; then
		case "$target" in
			*/*) ;;
			*)
				local is_ai_val
				is_ai_val="$([ "$ob" = "ai-proxy" ] || [ "$(printf '%s' "$route_info" | jq -r '.is_ai // false')" = "true" ] && echo true || echo false)"
				deep_info="$(probe_deep_check "$target" "$ob" "$is_ai_val")"
				;;
		esac
	fi

	printf '%s' "$route_info" | jq -c \
		--argjson ping "${ms:-null}" \
		--argjson vpn_running "$vpn_on" \
		--argjson deep "$deep_info" \
		'. + { ok: true, ping: $ping, vpn_running: $vpn_running, deep: $deep }'
}
