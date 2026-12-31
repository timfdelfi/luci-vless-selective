# shellcheck shell=sh disable=SC2154
# vless / lifecycle.sh — prepare, connect, disconnect, run.
# Подключается из /usr/bin/vless (общие переменные и функции живут там и в других модулях); отдельно не запускается.

# ---------------------------------------------------------------- запуск и остановка

# Адреса VPN-серверов подписки (ip proto port в $RUN/vpn_targets).
# Трафик устройств к этим серверам пускаем мимо туннеля: иначе VPN-клиент на телефоне или
# компьютере (с теми же серверами) оказывается «внутри» VPN роутера и перестаёт работать.
resolve_vpn_targets() {
	local out="$RUN/vpn_targets" bs host typ port proto ip to=""
	bs="$(cfg bootstrap_dns 77.88.8.8)"
	command -v timeout >/dev/null 2>&1 && to="timeout 5"
	rm -rf "$RUN/res"; mkdir -p "$RUN/res"; : > "$out.tmp"
	jq -r '.[] | select(.supported==true and .outbound!=null) | [.server, (.outbound.type // "x"), (.port|tostring)] | @tsv' "$SERVERS" 2>/dev/null | sort -u > "$RUN/vpn_hosts.tsv"
	pids=""
	while IFS="$TAB" read -r host typ port; do
		[ -n "$host" ] && [ -n "$port" ] || continue
		case "$host" in *:*) continue ;; esac
		proto=tcp; case "$typ" in hysteria2|hysteria|tuic|wireguard) proto=udp ;; esac
		if echo "$host" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$'; then
			echo "$host $proto $port" >> "$out.tmp"
		else
			( $to nslookup "$host" "$bs" 2>/dev/null | awk '/^Name:/{f=1;next} f&&/^Address/{print}' | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' |
				while read -r ip; do echo "$ip $proto $port"; done > "$RUN/res/$(printf '%s' "$host:$proto:$port" | md5sum | cut -c1-12)" ) &
			pids="$pids $!"
			join_jobs
		fi
	done < "$RUN/vpn_hosts.tsv"
	join_all
	cat "$RUN"/res/* >> "$out.tmp" 2>/dev/null
	sort -u "$out.tmp" > "$out"; rm -rf "$out.tmp" "$RUN/res" "$RUN/vpn_hosts.tsv"
}

cmd_prepare() {
	local ver major minor secret out
	: > "$RUN/last_error"
	command -v sing-box >/dev/null 2>&1 || { set_error "Не установлен sing-box. Установите: opkg update && opkg install sing-box (или apk add sing-box)"; return 1; }
	ver="$(sb_version)"; major="${ver%%.*}"; minor="${ver#*.}"; minor="${minor%%.*}"
	if [ "${major:-0}" -lt 1 ] || { [ "${major:-0}" -eq 1 ] && [ "${minor:-0}" -lt 12 ]; }; then
		set_error "Версия sing-box ($ver) слишком старая, нужна 1.12 или новее"; return 1
	fi
	[ -c /dev/net/tun ] || { modprobe tun 2>/dev/null; sleep 1; }
	[ -c /dev/net/tun ] || { set_error "Нет устройства /dev/net/tun. Установите: opkg install kmod-tun"; return 1; }
	secret="$(cat /proc/sys/kernel/random/uuid 2>/dev/null)"
	[ -n "$secret" ] || { set_error "Не удалось создать секрет API"; return 1; }
	if ! out="$(printf '%s' "$secret" | jq -n -L "$LIB" -f "$LIB/build.jq" --slurpfile servers "$SERVERS" --argjson s "$(effective_settings)" \
			--rawfile secret /dev/stdin --arg selected "$(cfg selected auto)" --arg logfile "$RUN/sing-box.log" 2>&1 > "$CONFIG.tmp")"; then
		set_error "$(echo "$out" | head -n3 | tr '\n' ' ')"; rm -f "$CONFIG.tmp"; return 1
	fi
	# Сначала проверяем временный файл и только потом заменяем рабочий: иначе
	# невалидный конфиг оставался бы на месте и ломал бы следующий запуск.
	if ! out="$(sing-box check -c "$CONFIG.tmp" 2>&1)"; then
		set_error "Конфиг не прошёл проверку: $(echo "$out" | head -n3 | tr '\n' ' ')"; rm -f "$CONFIG.tmp"; return 1
	fi
	chmod 600 "$CONFIG.tmp" && mv "$CONFIG.tmp" "$CONFIG" || {
		set_error "Не удалось сохранить конфигурацию"; rm -f "$CONFIG.tmp"; return 1
	}
	rm -f "$RUN/secret"
	: > "$RUN/sing-box.log"
	rm -f "$RUN/up_since" "$RUN/ip.json"
	if cfgb bypass_vpn 1; then resolve_vpn_targets; else rm -f "$RUN/vpn_targets"; fi
	return 0
}

# connect — (пере)запустить службу и сразу сказать, получилось ли поднять sing-box.
# Готовность туннеля интерфейс узнаёт сам, опрашивая status.
cmd_connect() {
	local i=0
	rm -f "$RUN/discord.vpn_only"   # пользователь включил VPN сам — это уже полноценный VPN
	: > "$RUN/last_error"
	# Старый экземпляр должен освободить vless0 до старта нового. procd не ждёт
	# полного завершения, поэтому новый sing-box не мог создать туннель, подключение
	# падало с ошибкой, и приходилось нажимать кнопку второй раз.
	/etc/init.d/vless stop >/dev/null 2>&1
	i=0
	while [ $i -lt 10 ] && is_running; do sleep 1; i=$((i + 1)); done
	i=0
	while [ $i -lt 5 ] && ip link show "$TUN" >/dev/null 2>&1; do sleep 1; i=$((i + 1)); done
	/etc/init.d/vless start >/dev/null 2>&1
	i=0
	while [ $i -lt 20 ]; do
		is_running && break
		[ -s "$RUN/last_error" ] && break
		sleep 1; i=$((i + 1))
	done
	if ! is_running; then
		json_err "$(cat "$RUN/last_error" 2>/dev/null | grep . || echo 'Не удалось запустить sing-box. Смотрите вкладку «Журнал».')"
		return 1
	fi
	jq -n -c '{ok:true,starting:true}'
}

cmd_disconnect() {
	rm -f "$RUN/discord.vpn_only"
	/etc/init.d/vless stop >/dev/null 2>&1
	# Журнал прошлой сессии убираем в сторону и начинаем чистый. Иначе ошибки,
	# случившиеся во время работы, всплывают потом как «Ошибка подключения»
	# уже после того, как пользователь отключился штатно.
	if [ -s "$RUN/sing-box.log" ]; then
		tail -n 400 "$RUN/sing-box.log" > "$RUN/sing-box.prev.log" 2>/dev/null
	fi
	: > "$RUN/sing-box.log"
	rm -f "$RUN/up_since" "$RUN/ip.json"
	: > "$RUN/last_error"
	jq -n -c '{ok:true}'
}

rotate_log() { # если лог больше 2 МБ — обрезаем, оставляя последние 200 строк
	local f="$RUN/sing-box.log"
	[ -f "$f" ] || return 0
	local size
	size="$(wc -c < "$f" 2>/dev/null || echo 0)"
	[ "$size" -gt 2097152 ] 2>/dev/null || return 0
	tail -n 200 "$f" > "$f.tmp" 2>/dev/null && cat "$f.tmp" > "$f"
	rm -f "$f.tmp"
}

cmd_run() {
	rm -f "$RUN/up_since" "$RUN/ip.json"
	rotate_log
	# Если предыдущий net_up ещё работает от прошлого запуска — убиваем его
	local old_p; old_p="$(cat "$RUN/net_up.pid" 2>/dev/null)"
	# pid из файла мог устареть (ранний выход net_up его не стирает) и достаться чужому
	# процессу — убиваем, только если это действительно наш скрипт и не мы сами.
	if [ -n "$old_p" ] && [ "$old_p" != "$$" ] && kill -0 "$old_p" 2>/dev/null \
		&& tr '\0' ' ' < "/proc/$old_p/cmdline" 2>/dev/null | grep -q 'vless'; then
		kill -9 "$old_p" 2>/dev/null
	fi
	# net_up ждёт появления туннеля до 40 с, поэтому его pid запоминаем: иначе
	# «Отключить» в этот момент удалял бы ещё не созданные правила, а net_up затем
	# добавил бы их после остановки службы, уведя трафик в мёртвый туннель.
	( net_up ) >/dev/null 2>&1 &
	printf '%s\n' "$!" > "$RUN/net_up.pid"
	exec sing-box run -D "$RUN" -c "$CONFIG" 2>>"$RUN/sing-box.log"
}

# ---------------------------------------------------------------- автозагрузка sing-box

# Определение архитектуры роутера для официальных релизов SagerNet/sing-box
singbox_arch_candidates() {
	local a o
	a="$(. /etc/openwrt_release 2>/dev/null; echo "$DISTRIB_ARCH")"
	[ -n "$a" ] || a="$(uname -m 2>/dev/null)"
	o="$(opkg print-architecture 2>/dev/null | awk '{print $2}' | grep -v '^all$' | tr '\n' ' ' 2>/dev/null)"
	case "$a $o" in
		*x86_64*|*amd64*)
			echo "linux-amd64" ;;
		*i386*|*i686*|*x86*)
			echo "linux-386" ;;
		*aarch64*|*arm64*)
			echo "linux-arm64" ;;
		*arm_cortex*|*armv7*|*armv8l*|*arm_arm1176*)
			echo "linux-armv7 linux-armv6 linux-armv5" ;;
		*armv6*)
			echo "linux-armv6 linux-armv5" ;;
		*arm*)
			echo "linux-armv7 linux-armv6 linux-armv5" ;;
		*mipsel_24kc*|*mipsel_74kc*|*mips32r2*el*|*mipsel*)
			echo "linux-mipsle-softfloat linux-mipsle-hardfloat" ;;
		*mips64el*)
			echo "linux-mips64le" ;;
		*mips64*)
			echo "linux-mips64" ;;
		*mips_24kc*|*mips_74kc*|*mips*)
			echo "linux-mips-softfloat linux-mips-hardfloat" ;;
		*riscv64*)
			echo "linux-riscv64" ;;
		*)
			echo "" ;;
	esac
}

sb_download() { # sb_download URL ФАЙЛ — скачать напрямую, а если не вышло и VPN поднят — через него
	curl -fsSL -m 120 --connect-timeout 10 -o "$2" "$1" 2>/dev/null && return 0
	if is_running; then
		curl -fsSL -m 120 --connect-timeout 10 -x "socks5h://127.0.0.1:$MIXED_PORT" -o "$2" "$1" 2>/dev/null && return 0
	fi
	return 1
}

# sb_release_json ФАЙЛ — данные релиза sing-box из GitHub API (с контрольными суммами).
# Тег можно закрепить: VLESS_SINGBOX_TAG=v1.12.0 vless fetch-core
sb_release_json() {
	local api="https://api.github.com/repos/SagerNet/sing-box/releases/latest"
	[ -n "${VLESS_SINGBOX_TAG:-}" ] && api="https://api.github.com/repos/SagerNet/sing-box/releases/tags/$VLESS_SINGBOX_TAG"
	sb_download "$api" "$1" && jq -e '.tag_name' "$1" >/dev/null 2>&1
}

cmd_fetch_core() { # fetch-core [force]
	local archs tag ver found="" w c url name want have bin_dir="${VLESS_BIN_DIR:-/usr/bin}"
	archs="$(singbox_arch_candidates)"
	[ -n "$archs" ] || { json_err "Не удалось определить архитектуру роутера ($(uname -m 2>/dev/null))"; return 1; }

	local free_flash
	free_flash="$(df -k "$bin_dir" 2>/dev/null | awk 'NR==2{print $4}')"
	[ -n "$free_flash" ] || free_flash="$(df -k /overlay 2>/dev/null | awk 'NR==2{print $4}')"
	[ -n "$free_flash" ] || free_flash="$(df -k / 2>/dev/null | awk 'NR==2{print $4}')"
	if [ -n "$free_flash" ] && [ "$free_flash" -lt 25000 ]; then
		json_err "Недостаточно места во flash для sing-box (${free_flash} КБ свободно, требуется ~30 МБ)"
		return 1
	fi

	if [ "$1" != force ] && command -v sing-box >/dev/null 2>&1; then
		ver="$(sb_version)"
		local maj min
		maj="${ver%%.*}"; min="${ver#*.}"; min="${min%%.*}"
		if [ "${maj:-0}" -gt 1 ] || { [ "${maj:-0}" -eq 1 ] && [ "${min:-0}" -ge 12 ]; }; then
			jq -n -c --arg ver "$ver" '{ok:true,already_installed:true,version:$ver}'
			return 0
		fi
	fi

	w="$(mktemp -d /tmp/sb-fetch.XXXXXX 2>/dev/null || echo "/tmp/sb-fetch-$$")"
	mkdir -p "$w"
	# Релиз и sha256 берём из GitHub API: sing-box ставится под root, поэтому
	# непроверенный архив не устанавливаем и запасной версии «с потолка» нет.
	sb_release_json "$w/release.json" || {
		rm -rf "$w"
		json_err "Не удалось получить данные релиза sing-box (лимит GitHub API или нет сети). Повторите позже."
		return 1
	}
	tag="$(jq -r '.tag_name' "$w/release.json")"
	ver="${tag#v}"

	for c in $archs; do
		rm -rf "$w/extract"
		mkdir -p "$w/extract"
		name="sing-box-${ver}-${c}.tar.gz"
		want="$(jq -r --arg n "$name" '.assets[]? | select(.name==$n) | .digest // empty' "$w/release.json" 2>/dev/null)"
		want="${want#sha256:}"
		[ -n "$want" ] || continue
		url="https://github.com/SagerNet/sing-box/releases/download/${tag}/${name}"
		rm -f "$w/sb.tar.gz"
		sb_download "$url" "$w/sb.tar.gz" || continue
		have="$(sha256sum "$w/sb.tar.gz" 2>/dev/null | awk '{print $1}')"
		if [ -z "$have" ] || [ "$have" != "$want" ]; then
			logger -t vless "fetch-core: контрольная сумма $name не совпала, архив отброшен" 2>/dev/null
			continue
		fi
		tar -xzf "$w/sb.tar.gz" -C "$w/extract" 2>/dev/null || continue
		rm -f "$w/sb.tar.gz"
		found="$(find "$w/extract" -name sing-box -type f 2>/dev/null | head -n1)"
		[ -n "$found" ] || continue
		chmod 755 "$found"
		if "$found" version >/dev/null 2>&1; then
			break
		else
			found=""
		fi
	done

	if [ -z "$found" ]; then
		rm -rf "$w"
		json_err "Не удалось загрузить проверенный бинарник sing-box для архитектуры: $archs (или не совпала контрольная сумма)"
		return 1
	fi

	[ -d "$bin_dir" ] || bin_dir="/bin"
	cp "$found" "$bin_dir/sing-box.new" && chmod 755 "$bin_dir/sing-box.new" && mv "$bin_dir/sing-box.new" "$bin_dir/sing-box" || {
		rm -rf "$w"
		json_err "Не удалось записать $bin_dir/sing-box (недостаточно места?)"
		return 1
	}
	ver="$("$bin_dir/sing-box" version 2>/dev/null | head -n1 | awk '{print $3}')"
	rm -rf "$w"
	jq -n -c --arg ver "$ver" '{ok:true,installed:true,version:$ver}'
}

