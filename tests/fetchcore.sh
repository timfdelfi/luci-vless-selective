#!/bin/sh
# Тесты vless fetch-core: архив sing-box ставится только при совпадении sha256 из данных релиза.
#   sh tests/fetchcore.sh
cd "$(dirname "$0")/.." || exit 1
ROOT="$PWD"
fail=0
ok()  { printf '  ok   %s\n' "$1"; }
bad() { printf '  FAIL %s\n' "$1"; fail=1; }

W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin" "$W/etc" "$W/run" "$W/inst" "$W/pkg/sing-box-9.9.9-linux-amd64" "$W/srv"

printf '#!/bin/sh\necho "sing-box version 9.9.9"\n' > "$W/pkg/sing-box-9.9.9-linux-amd64/sing-box"
chmod +x "$W/pkg/sing-box-9.9.9-linux-amd64/sing-box"
tar -czf "$W/srv/sing-box-9.9.9-linux-amd64.tar.gz" -C "$W/pkg" sing-box-9.9.9-linux-amd64
GOOD="$(sha256sum "$W/srv/sing-box-9.9.9-linux-amd64.tar.gz" | awk '{print $1}')"

# заглушки: uname (архитектура) и curl (API релиза + архив из $W/srv)
printf '#!/bin/sh\necho x86_64\n' > "$W/bin/uname"
cat > "$W/bin/curl" <<'EOF2'
#!/bin/sh
out="" url=""
while [ $# -gt 0 ]; do
	case "$1" in -o) out="$2"; shift ;; -m|--connect-timeout|-x|-H|-A) shift ;; -*) ;; *) url="$1" ;; esac
	shift
done
case "$url" in
	*/releases/latest|*/releases/tags/*) cp "$FAKE_RELEASE" "$out" ;;
	*/download/*) cp "$FAKE_SRV/${url##*/}" "$out" 2>/dev/null || exit 22 ;;
	*) exit 22 ;;
esac
EOF2
chmod +x "$W/bin/uname" "$W/bin/curl"

run_fc() { # run_fc ХЭШ — вернуть JSON fetch-core
	printf '{"tag_name":"v9.9.9","assets":[{"name":"sing-box-9.9.9-linux-amd64.tar.gz","digest":"sha256:%s"}]}' "$1" > "$W/release.json"
	rm -f "$W/inst/sing-box"
	PATH="$W/bin:$PATH" FAKE_RELEASE="$W/release.json" FAKE_SRV="$W/srv" \
		VLESS_DIR="$W/etc" VLESS_RUN="$W/run" VLESS_LIB="$ROOT/root/usr/share/vless" VLESS_BIN_DIR="$W/inst" \
		UCI_DB="$W/uci.db" sh "$ROOT/root/usr/bin/vless" fetch-core force 2>/dev/null
}

echo "== fetch-core: проверка sha256"
out="$(run_fc "$GOOD")"
if [ "$(printf '%s' "$out" | jq -r '.ok')" = true ] && [ -x "$W/inst/sing-box" ]; then ok "верная сумма: бинарник установлен"; else bad "верная сумма: не установлен ($out)"; fi

out="$(run_fc "0000000000000000000000000000000000000000000000000000000000000000")"
if [ "$(printf '%s' "$out" | jq -r '.ok')" = false ] && [ ! -e "$W/inst/sing-box" ]; then ok "неверная сумма: архив отброшен, ничего не установлено"; else bad "неверная сумма: установлен непроверенный архив ($out)"; fi

out="$(run_fc "")"
if [ "$(printf '%s' "$out" | jq -r '.ok')" = false ] && [ ! -e "$W/inst/sing-box" ]; then ok "суммы нет в релизе: установка отклонена"; else bad "суммы нет: установлено без проверки ($out)"; fi

grep -q 'v1.14.4' root/usr/share/vless/lib/lifecycle.sh && bad "в fetch-core осталась жёсткая запасная версия" || ok "жёсткой запасной версии нет"

printf '#!/bin/sh\necho "sing-box version 2.0.0"\n' > "$W/inst/sing-box"
chmod +x "$W/inst/sing-box"
out="$(PATH="$W/inst:$W/bin:$PATH" VLESS_DIR="$W/etc" VLESS_RUN="$W/run" VLESS_LIB="$ROOT/root/usr/share/vless" VLESS_BIN_DIR="$W/inst" UCI_DB="$W/uci.db" sh "$ROOT/root/usr/bin/vless" fetch-core 2>/dev/null)"
if [ "$(printf '%s' "$out" | jq -r '.ok == true and .already_installed == true and .version == "2.0.0"')" = true ]; then
	ok "установленный sing-box 2.0.0 распознаётся как актуальный"
else
	bad "sing-box 2.0.0: $out"
fi

[ "$fail" = 0 ] && echo "ТЕСТЫ FETCH-CORE ПРОЙДЕНЫ" || { echo "ЕСТЬ ОШИБКИ"; exit 1; }
