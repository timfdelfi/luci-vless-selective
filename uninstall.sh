#!/bin/sh
# Удаление VPN (luci-vless-selective).  sh uninstall.sh [--purge]
# По умолчанию сохраняются серверы и подписки (/etc/vless), чтобы после
# переустановки не вводить всё заново. С --purge удаляется и база с ключами.
PURGE="$1"

say()  { printf '%s\n' "$*"; }

say "Останавливаю VPN"
/etc/init.d/vless stop 2>/dev/null
/etc/init.d/vless disable 2>/dev/null
/usr/bin/vless net-down 2>/dev/null

say "Останавливаю обход Discord (zapret)"
# Возвращает flow offloading, если его отключал модуль, и убирает свои правила nftables.
if [ -x /usr/bin/vless-discord ]; then
	uci -q set vless.main.discord_mode=off && uci -q commit vless
	/usr/bin/vless-discord apply >/dev/null 2>&1
fi
/etc/init.d/vless-discord stop 2>/dev/null
/etc/init.d/vless-discord disable 2>/dev/null
nft delete table inet vless_dpi 2>/dev/null

say "Убираю задачу автообновления"
# grep -v отнимает 1 и когда строк не осталось; код 2 означает настоящую ошибку.
if [ -f /etc/crontabs/root ]; then
	grep -v -F -e '/usr/bin/vless update-all' -e '/usr/bin/vless-discord ' /etc/crontabs/root > /tmp/cron.vless 2>/dev/null
	[ $? -le 1 ] && mv /tmp/cron.vless /etc/crontabs/root || rm -f /tmp/cron.vless
fi

say "Удаляю файлы"
rm -f /usr/bin/vless /usr/bin/vless-discord /etc/init.d/vless /etc/init.d/vless-discord /usr/libexec/rpcd/vless \
      /usr/share/rpcd/acl.d/luci-vless-selective.json /usr/share/luci/menu.d/luci-vless-selective.json \
      /usr/share/nftables.d/chain-pre/input/20-vless.nft /usr/share/nftables.d/chain-pre/forward/20-vless.nft \
      /etc/uci-defaults/90-vless

# Остатки DNS-настройки: без них dnsmasq продолжил бы спрашивать несуществующий 127.0.0.77.
stale=0
if [ -f /var/run/vless/filter_aaaa.prev ]; then
	prev_fa="$(cat /var/run/vless/filter_aaaa.prev 2>/dev/null || echo 0)"
	if [ "$prev_fa" = "0" ] || [ -z "$prev_fa" ]; then
		uci -q delete dhcp.@dnsmasq[0].filter_aaaa
	else
		uci -q set "dhcp.@dnsmasq[0].filter_aaaa=$prev_fa"
	fi
	uci -q commit dhcp
	rm -f /var/run/vless/filter_aaaa.prev
	stale=1
fi
for d in /tmp/dnsmasq*.d; do
	[ -f "$d/vless.conf" ] && { rm -f "$d/vless.conf"; stale=1; }
done

rm -rf /usr/share/vless /www/luci-static/resources/view/vless /var/run/vless /etc/vless-discord

if [ "$PURGE" = "--purge" ]; then
	# Здесь лежат UUID, пароли и токены подписок. Без --purge они остаются.
	rm -f /etc/config/vless
	if [ -L /etc/vless ] || mountpoint -q /etc/vless 2>/dev/null; then
		find /etc/vless/ -mindepth 1 -delete 2>/dev/null || true
	else
		rm -rf /etc/vless
	fi
	say "База серверов, подписок и конфигурация удалены (/etc/vless, /etc/config/vless)."
else
	say "Серверы, подписки и настройки сохранены в /etc/vless и /etc/config/vless (удалить: sh uninstall.sh --purge)."
fi
[ "$stale" = 1 ] && /etc/init.d/dnsmasq restart >/dev/null 2>&1
/etc/init.d/rpcd restart >/dev/null 2>&1
/etc/init.d/firewall reload >/dev/null 2>&1
/etc/init.d/cron restart >/dev/null 2>&1
rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache 2>/dev/null
say "VPN удалён."