#!/bin/sh
# Сборка установочных пакетов без OpenWrt SDK.
#   sh build.sh   ->   dist/vless-vpn.zip (Windows), dist/vless-vpn.tar.gz и dist/luci-vless-selective_<версия>_all.ipk
#   MINIFY=1 sh build.sh   то же, но main.js минифицируется (нужны node и сеть для terser; см. ci/minify-js.sh)
set -e
cd "$(dirname "$0")"
VER="$(tr -d '\r\n' < VERSION)"
printf '%s\n' "$VER" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+-[0-9]+$' || {
	echo "Некорректная версия в VERSION: $VER" >&2
	exit 1
}
OUT="$PWD/dist"; W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT
mkdir -p "$OUT"
# Каталог интерфейса, который попадёт в пакеты: по умолчанию исходный, с MINIFY=1 — с минифицированным main.js.
HT="$PWD/htdocs"
if [ "${MINIFY:-0}" = 1 ]; then
	cp -a htdocs "$W/htdocs"
	sh ci/minify-js.sh "$W/htdocs/luci-static/resources/view/vless/main.js"
	HT="$W/htdocs"
fi
# Старые артефакты (в т. ч. .ipk прежних версий) не должны переживать пересборку.
rm -f "$OUT"/vless-vpn.* "$OUT"/luci-vless-selective_*_all.ipk* "$OUT"/install.sh "$OUT"/SHA256SUMS
# Отдельный install.sh нужен для установки одной строкой из релиза.
sed 's/\r$//' install.sh > "$OUT/install.sh"

# 1) универсальный установщик (opkg и apk)
mkdir -p "$W/vless-vpn"
cp -a root install.sh uninstall.sh INSTALL.bat VERSION "$W/vless-vpn/"
cp -a "$HT" "$W/vless-vpn/htdocs"
chmod 0755 "$W/vless-vpn/root/usr/bin/vless" "$W/vless-vpn/root/usr/bin/vless-discord" "$W/vless-vpn/root/usr/libexec/rpcd/vless" \
	"$W/vless-vpn/root/etc/init.d/vless" "$W/vless-vpn/root/etc/init.d/vless-discord" "$W/vless-vpn/root/etc/uci-defaults/90-vless" \
	"$W/vless-vpn/install.sh" "$W/vless-vpn/uninstall.sh"
find "$W/vless-vpn" -type f ! -name INSTALL.bat -exec sed -i 's/\r$//' {} +
tar --owner=0 --group=0 --numeric-owner -C "$W" -czf "$OUT/vless-vpn.tar.gz" vless-vpn
# zip для Windows: распаковать и запустить INSTALL.bat
if command -v zip >/dev/null 2>&1; then
	( cd "$W" && zip -qr "$OUT/vless-vpn.zip" vless-vpn )
elif command -v powershell.exe >/dev/null 2>&1 && command -v cygpath >/dev/null 2>&1; then
	( cd "$W" && powershell.exe -NoProfile -Command "Compress-Archive -Path 'vless-vpn' -DestinationPath '$(cygpath -w "$OUT/vless-vpn.zip")' -Force" )
else
	echo "zip не найден — vless-vpn.zip не создан"
fi

# 2) .ipk для opkg (OpenWrt 24.10 и старше)
if command -v ar >/dev/null 2>&1; then
	mkdir -p "$W/data/www" "$W/ctl"
	cp -a root/. "$W/data/"
	chmod 0755 "$W/data/usr/bin/vless" "$W/data/usr/bin/vless-discord" "$W/data/usr/libexec/rpcd/vless" \
		"$W/data/etc/init.d/vless" "$W/data/etc/init.d/vless-discord" "$W/data/etc/uci-defaults/90-vless"
	cp -a "$HT"/. "$W/data/www/"
	find "$W/data" "$W/ctl" -type f -exec sed -i 's/\r$//' {} +
	cat > "$W/ctl/control" <<C
Package: luci-vless-selective
Version: $VER
Depends: luci-base, rpcd, sing-box, kmod-tun, curl, jq, ca-bundle, ip-full, nftables, kmod-nft-queue, kmod-nfnetlink-queue
Section: luci
Architecture: all
Maintainer: $(sed -n 's/^PKG_MAINTAINER:=//p' Makefile)
Description: VPN для OpenWrt: вставил ссылку, нажал кнопку, работает
C
	echo /etc/config/vless > "$W/ctl/conffiles"
	cat > "$W/ctl/postinst" <<'C'
#!/bin/sh
[ -n "$IPKG_INSTROOT" ] && exit 0
[ -x /etc/uci-defaults/90-vless ] && { sh /etc/uci-defaults/90-vless; rm -f /etc/uci-defaults/90-vless; }
/etc/init.d/rpcd restart >/dev/null 2>&1
/etc/init.d/firewall reload >/dev/null 2>&1
rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache 2>/dev/null
exit 0
C
	cat > "$W/ctl/prerm" <<'C'
#!/bin/sh
[ -n "$IPKG_INSTROOT" ] && exit 0
/etc/init.d/vless stop >/dev/null 2>&1
/etc/init.d/vless disable >/dev/null 2>&1
/etc/init.d/vless-discord stop >/dev/null 2>&1
/etc/init.d/vless-discord disable >/dev/null 2>&1
exit 0
C
	cat > "$W/ctl/postrm" <<'C'
#!/bin/sh
# Удаление пакета: чистим сеть и конфигурацию. openwrt передаёт код в $1
# (remove | purge | upgrade), поэтому ключи удаляются только при purge.
[ -n "$IPKG_INSTROOT" ] && exit 0
[ -x /usr/bin/vless ] && /usr/bin/vless net-down >/dev/null 2>&1
nft delete table inet vless_dpi >/dev/null 2>&1
# Конфиг удаляем только при purge: при обычном remove настройки должны пережить переустановку.
[ "$1" = "purge" ] && rm -f /etc/config/vless
rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache 2>/dev/null
/etc/init.d/firewall reload >/dev/null 2>&1
exit 0
C
	chmod 0755 "$W/ctl/postinst" "$W/ctl/prerm" "$W/ctl/postrm"
	( cd "$W/ctl" && tar --owner=0 --group=0 --numeric-owner -czf "$W/control.tar.gz" . )
	( cd "$W/data" && tar --owner=0 --group=0 --numeric-owner -czf "$W/data.tar.gz" . )
	echo 2.0 > "$W/debian-binary"
	( cd "$W" && ar -cr "$OUT/luci-vless-selective_${VER}_all.ipk" debian-binary data.tar.gz control.tar.gz )
else
	echo "ar не найден (нужен пакет binutils) — luci-vless-selective_${VER}_all.ipk не создан" >&2
fi

# 3) Контрольные суммы. Архив устанавливается под root прямо на роутер, поэтому
# пользователь должен иметь возможность сверить то, что скачал.
# Список файлов собирается циклом: «zip» может не собраться, и падать на этом
# нельзя — остальные артефакты всё равно полезны.
( cd "$OUT" || exit 1
	for f in vless-vpn.tar.gz vless-vpn.zip "luci-vless-selective_${VER}_all.ipk" install.sh; do
		[ -f "$f" ] || continue
		sha256sum "$f"
	done > SHA256SUMS
	for f in vless-vpn.tar.gz vless-vpn.zip "luci-vless-selective_${VER}_all.ipk" install.sh; do
		if [ -f "$f" ]; then sha256sum "$f" > "$f.sha256"; fi
	done )
ls -l "$OUT"
