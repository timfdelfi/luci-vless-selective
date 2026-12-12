# shellcheck shell=sh disable=SC2154
# vless / selective.sh — выборочная маршрутизация (режим «только выбранные»).
# Подключается из /usr/bin/vless (общие переменные и функции живут там и в других модулях); отдельно не запускается.

# ---------------------------------------------------------------- выборочная маршрутизация
# «Только выбранные сервисы»: весь трафик в туннель НЕ заворачиваем. nftables помечает только пакеты
# к адресам из набора vpn4 — его наполняет dnsmasq по доменам выбранных сервисов (nftset) и пресеты
# с подсетями. Помеченные пакеты уходят в туннель, остальные идут обычной маршрутизацией мимо sing-box.

SEL_MARK=0x64
SEL_SET="vpn4"

# selective_lists — строки «D домен» и «C подсеть» для выбранных пресетов и своих сайтов
selective_lists() {
	local keys pd dd
	keys="$(effective_settings | jq -c '.presets // []')"
	pd="$(effective_settings | jq -c '.proxy_domains // []')"
	dd="$(effective_settings | jq -c '.direct_domains // []')"
	jq -n -r -L "$LIB" --argjson keys "$keys" --argjson pd "$pd" --argjson dd "$dd" '
		include "presets";
		def isdigits: length > 0 and (explode | all(. >= 48 and . <= 57));
		def is_ip: (split("/")[0]) as $a
			| ((($a | split(".")) | length) == 4 and (($a | split(".")) | all(isdigits)))
			  or ($a | contains(":"));
		def is_ip4: (split("/")[0]) as $a
			| ((($a | split(".")) | length) == 4 and (($a | split(".")) | all(isdigits)));
		def clean_dom: ascii_downcase | ltrimstr("*.") | ltrimstr(".") | select(. != "" and (contains("*") | not));
		($dd | map(select(type == "string") | clean_dom)) as $excl
		| [
			( $keys[] as $k | (presets[$k].domains // [])[] | ascii_downcase | select(. as $d | ($excl | index($d)) == null) | "D " + . ),
			( $keys[] as $k | (presets[$k].cidrs // [])[] | select(is_ip4) | "C " + . ),
			# Набор vpn4 объявлен как ipv4_addr, поэтому IPv6-подсети в него попасть не могут.
			# Раньше такая строка ломала nft add element целиком и отключала ВСЕ подсети разом.
			( $pd[] | select(type == "string") | clean_dom
				| select(. as $d | ($excl | index($d)) == null)
				| if is_ip4 then "C " + . elif is_ip then empty else "D " + . end )
		  ] | unique | .[]
	' 2>/dev/null
}

# selective_nft_conf — правила nftables для режима «выбранные»
selective_nft_conf() {
	local csv="" d rule set_decl="" dot_filter="" discord_udp=""
	for d in $(eff devices); do
		valid_cidr "$d" && csv="${csv:+$csv, }$d"
	done
	if effective_settings | jq -e '(.zapret_udp != true) and ((.presets // []) | index("discord") != null)' >/dev/null 2>&1; then
		discord_udp="udp dport { 19294-19344, 50000-50100 } meta mark set $SEL_MARK"
	fi
	case "$(eff mode)" in
		include)
			if [ -n "$csv" ]; then
				rule="ip saddr { $csv } ip daddr @$SEL_SET meta mark set $SEL_MARK"
				dot_filter="ip saddr { $csv } "
			else
				rule=""
				dot_filter="return"
			fi ;;
		exclude)
			if [ -n "$csv" ]; then
				set_decl="  set excluded_devs { type ipv4_addr; flags interval; elements = { $csv }; }"
				rule="ip saddr != @excluded_devs ip daddr @$SEL_SET meta mark set $SEL_MARK"
				dot_filter="ip saddr != @excluded_devs "
			else
				rule="ip daddr @$SEL_SET meta mark set $SEL_MARK"
				dot_filter=""
			fi ;;
		*)  rule="ip daddr @$SEL_SET meta mark set $SEL_MARK"
		    dot_filter="" ;;
	esac
	echo "table inet vless {"
	[ -n "$set_decl" ] && echo "$set_decl"
	# Набор живёт до перезапуска службы: dnsmasq добавляет элементы без таймаута,
	# поэтому старые адреса сами не исчезают — зато переподключение всегда чистит набор.
	echo "  set $SEL_SET { type ipv4_addr; flags interval; auto-merge; }"
	echo "  chain pre { type filter hook prerouting priority -150; policy accept;"
	[ -n "$rule" ] && echo "    $rule"
	if [ -n "$discord_udp" ] && [ "$dot_filter" != "return" ]; then
		echo "    ${dot_filter}${discord_udp}"
	fi
	echo "  }"
	# Блокировка DoT (порт 853) в forward-цепочке (reject в prerouting не поддержан на старых ядрах),
	# чтобы смартфоны с «Частным DNS» автоматически откатывались на dnsmasq роутера.
	if [ "$dot_filter" != "return" ]; then
		echo "  chain dot_fwd { type filter hook forward priority -10; policy accept;"
		echo "    ${dot_filter}tcp dport 853 reject with tcp reset"
		echo "    ${dot_filter}udp dport 853 reject"
		echo "  }"
	fi
	echo "}"
}

# selective_up — включить выборочный режим; при неудаче возвращает 1 (тогда работает обычный режим)
selective_up() {
	local lines c
	if ! dnsmasq --version 2>/dev/null | tr " \t" "\n" | grep -qx nftset; then
		logger -t vless "dnsmasq собран без nftset: выборочный режим недоступен, используется обычный (установите dnsmasq-full)" 2>/dev/null
		return 1
	fi
	lines="$(selective_lists)"
	if [ "$(cfg dns_mode vpn)" = "vpn" ]; then
		printf '%s\n' "$lines" | awk -v s="$SEL_SET" '$1=="D"{print "nftset=/" $2 "/4#inet#vless#" s}' > "$RUN/nftset.conf"
	else
		# При системном DNS выбранные домены всё равно резолвим через sing-box (dns-remote),
		# чтобы провайдерская подмена DNS не портила набор vpn4.
		printf '%s\n' "$lines" | awk -v s="$SEL_SET" -v dns="$DNS_LISTEN" '$1=="D"{print "server=/" $2 "/" dns "\nnftset=/" $2 "/4#inet#vless#" s}' > "$RUN/nftset.conf"
	fi
	selective_nft_conf > "$RUN/nft.conf"
	if ! nft -f "$RUN/nft.conf" 2>"$RUN/nft.err"; then
		logger -t vless "nft: не удалось включить выборочный режим: $(head -c 200 "$RUN/nft.err" 2>/dev/null)" 2>/dev/null
		rm -f "$RUN/nftset.conf"; nft delete table inet vless 2>/dev/null
		return 1
	fi
	c="$(printf '%s\n' "$lines" | awk '$1=="C"{s = s (s ? "," : "") $2} END{print s}')"
	if [ -n "$c" ]; then
		# nft откатывает add element целиком, если хотя бы один элемент негодный.
		# Поэтому сначала пробуем всё сразу, а при отказе — по одному, чтобы потеря
		# одной кривой подсети не отключала все остальные.
		nft add element inet vless "$SEL_SET" "{ $c }" 2>/dev/null ||
			printf '%s\n' "$c" | tr ',' '\n' | while read -r one; do
				[ -n "$one" ] && nft add element inet vless "$SEL_SET" "{ $one }" 2>/dev/null
			done
	fi
	# Если в наборе пусто, маркировать нечего: трафик пойдёт мимо туннеля, но VPN
	# покажет себя подключённым. Честнее сообщить об этом, чем вернуть 0.
	if [ -z "$c" ] && ! printf '%s\n' "$lines" | grep -q '^D '; then
		logger -t vless "выборочный режим: нет ни доменов, ни подсетей — трафик в туннель не пойдёт (проверьте «Настройки → Маршрутизация»)" 2>/dev/null
		rm -f "$RUN/nftset.conf"; nft delete table inet vless 2>/dev/null
		return 1
	fi
	return 0
}

selective_down() {
	nft delete table inet vless 2>/dev/null
	rm -f "$RUN/nftset.conf" "$RUN/nft.conf"
}
