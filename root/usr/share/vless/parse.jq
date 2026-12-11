# parse.jq — преобразует ссылки (vless://, vmess://, trojan://, ss://, hysteria2://)
# и Xray-JSON подписки в серверы формата sing-box.
#
#   jq -R -n -r --arg mode links -f parse.jq < список_ссылок.txt
#   jq    -n -r --arg mode json  -f parse.jq < подписка.json
#
# На выходе по одной строке на сервер:  <ключ>\t<json сервера>
# Ключ нужен оболочке, чтобы получить стабильный id (md5 от ключа).

# ======================================================================
# Помощники БЕЗ регулярных выражений.
# На многих роутерах jq собран без библиотеки Oniguruma: test/match/capture/sub/gsub
# там падают, а разбор ссылок «молча» возвращает пустой список. Поэтому здесь
# используются только split/explode/startswith и т.п.
# ======================================================================

def isws: . == 32 or . == 9 or . == 10 or . == 13;
def strip: explode | until(length == 0 or (.[0] | isws | not); .[1:]) | until(length == 0 or (.[-1] | isws | not); .[:-1]) | implode;
def nows: explode | map(select(isws | not)) | implode;
def isdigits: length > 0 and (explode | all(. >= 48 and . <= 57));

# разрезать по первому / последнему разделителю: [до, после|null]
def cut1($sep): split($sep) as $p | if ($p | length) > 1 then [$p[0], ($p[1:] | join($sep))] else [$p[0], null] end;
def cutlast($sep): split($sep) as $p | if ($p | length) > 1 then [($p[:-1] | join($sep)), $p[-1]] else [null, $p[0]] end;

def hexv:
  if . >= 48 and . <= 57 then . - 48
  elif . >= 65 and . <= 70 then . - 55
  elif . >= 97 and . <= 102 then . - 87
  else null end;

# массив байт UTF-8 -> массив кодовых точек
def b2c:
  . as $b | ($b | length) as $n
  | { i: 0, out: [] }
  | until(.i >= $n;
      $b[.i] as $c
      | if $c < 128 then .out += [$c] | .i += 1
        elif $c >= 240 and (.i + 3) < $n then
          .out += [($c - 240) * 262144 + ($b[.i+1] - 128) * 4096 + ($b[.i+2] - 128) * 64 + ($b[.i+3] - 128)] | .i += 4
        elif $c >= 224 and $c < 240 and (.i + 2) < $n then
          .out += [($c - 224) * 4096 + ($b[.i+1] - 128) * 64 + ($b[.i+2] - 128)] | .i += 3
        elif $c >= 192 and $c < 224 and (.i + 1) < $n then
          .out += [($c - 192) * 64 + ($b[.i+1] - 128)] | .i += 2
        else .out += [65533] | .i += 1 end)
  | .out;

# %XX -> символы (с учётом UTF-8)
def pct:
  if type != "string" then .
  elif contains("%") | not then .
  else
    explode as $e | ($e | length) as $n
    | { i: 0, out: [], buf: [] }
    | until(.i >= $n;
        $e[.i] as $c
        | if $c == 37 and (.i + 2) < $n
             and (($e[.i+1] | hexv) != null) and (($e[.i+2] | hexv) != null)
          then .buf += [($e[.i+1] | hexv) * 16 + ($e[.i+2] | hexv)] | .i += 3
          else .out += (.buf | b2c) | .buf = [] | .out += [$c] | .i += 1 end)
    | (.out + (.buf | b2c)) | implode
  end;

# base64 (обычный и url-safe, с паддингом и без, с переводами строк)
def b64:
  explode
  | map(if . == 45 then 43 elif . == 95 then 47 else . end)
  | map(select(. != 61 and (isws | not)))
  | implode
  | . + ("===="[0: ((4 - (length % 4)) % 4)])
  | @base64d;
def b64safe: try b64 catch "";

def qparse:
  if . == null or . == "" then {}
  else split("&") | map(select(length > 0) | cut1("=") | { key: .[0], value: ((.[1] // "") | pct) })
       | from_entries end;

# scheme://[user@]host[:port][/path][?query][#fragment]
def urlparse:
  cut1("://") as $s
  | if $s[1] == null then error("не ссылка") else . end
  | ($s[1] | cut1("#")) as $f
  | ($f[0] | cut1("?")) as $q
  | ($q[0] | split("/")[0]) as $auth
  | ($auth | cutlast("@")) as $ua
  | ($ua[1]) as $hp
  | (if ($hp | startswith("["))
     then ($hp[1:] | cut1("]")) as $b | [$b[0], (($b[1] // "") | ltrimstr(":"))]
     else ($hp | cut1(":")) | [.[0], (.[1] // "")] end) as $h
  | { scheme: ($s[0] | ascii_downcase),
      user: ($ua[0] | if . == null then null else pct end),
      userraw: $ua[0],
      host: $h[0],
      port: (if ($h[1] | isdigits) then ($h[1] | tonumber) else null end),
      query: ($q[1] | qparse),
      frag: (($f[1] // "") | pct) };

def truthy: . == "1" or . == "true" or . == true;
def nonempty: if . == null or . == "" then null else . end;
def parse_port:
  if . == null then null
  elif type == "number" then .
  elif (type == "string" and isdigits) then tonumber
  else null end;
def valid_hp($host; $port): ($host | nonempty) != null and $port != null and $port >= 1 and $port <= 65535;

# ---- транспорт ----
def transport($net; $host; $path; $svc; $htype):
  ($net // "tcp") as $n
  | if   $n == "ws" then
      { type: "ws", path: ($path // "/"), headers: (if $host then { Host: $host } else null end) }
    elif $n == "grpc" or $n == "gun" then
      { type: "grpc", service_name: ($svc // "") }
    elif $n == "h2" or $n == "http" then
      { type: "http", host: (if $host then ($host | split(",")) else null end), path: ($path // "/") }
    elif $n == "httpupgrade" then
      { type: "httpupgrade", host: $host, path: ($path // "/") }
    elif ($n == "tcp" or $n == "raw" or $n == "") and ($htype != "http") then null
    else { unsupported: ("транспорт " + $n + " не поддерживается") } end;

def tlsobj($sec; $q; $net):
  if $sec == "tls" or $sec == "reality" then
    { enabled: true,
      server_name: (($q.sni | nonempty) // ($q.peer | nonempty) // (if $net == "ws" or $net == "httpupgrade" then ($q.host | nonempty) else null end)),
      insecure: (if ($q.allowInsecure | truthy) or ($q.insecure | truthy) then true else null end),
      alpn: (($q.alpn | nonempty) | if . then split(",") else null end),
      utls: (if $sec == "reality" or ($q.fp | nonempty) then { enabled: true, fingerprint: (($q.fp | nonempty) // "chrome") } else null end),
      reality: (if $sec == "reality" then { enabled: true, public_key: ($q.pbk // ""), short_id: ($q.sid // "") } else null end) }
  else null end;

def clean:
  walk(if type == "object" then with_entries(select(.value != null and .value != "")) else . end);

def mk($proto; $name; $host; $port; $net; $sec; $ob):
  ($ob | clean) as $o
  | ($o.transport.unsupported // $o.unsupported) as $bad
  | { name: ($name | nonempty // ($host + ":" + ($port | tostring))),
      proto: $proto, server: $host, port: $port, net: ($net // "tcp"), sec: ($sec // "none"),
      supported: ($bad == null), reason: $bad,
      outbound: (if $bad then null else $o end) };

# ---- vless ----
def vless($u):
  $u.query as $q
  | ($u.port // 443) as $port
  | (($q.type | nonempty) // "tcp") as $net
  | (($q.security | nonempty) // "none") as $sec
  | transport($net; ($q.host | nonempty); ($q.path | nonempty); (($q.serviceName // $q.service_name) | nonempty); ($q.headerType | nonempty)) as $tr
  | if (valid_hp($u.host; $port) | not) or (($u.user | nonempty) == null) then
      mk("vless"; $u.frag; ($u.host // ""); ($port // 0); $net; $sec; { unsupported: "некорректная ссылка VLESS" })
    elif (($q.encryption | nonempty) // "none") != "none" then
      mk("vless"; $u.frag; $u.host; $port; $net; $sec; { unsupported: "VLESS encryption не поддерживается" })
    else
      mk("vless"; $u.frag; $u.host; $port; $net; $sec; {
        type: "vless", server: $u.host, server_port: $port, uuid: $u.user,
        flow: ($q.flow | nonempty), packet_encoding: "xudp",
        tls: tlsobj($sec; $q; $net), transport: $tr })
    end;

# ---- trojan ----
def trojan($u):
  $u.query as $q
  | ($u.port // 443) as $port
  | (($q.type | nonempty) // "tcp") as $net
  | (($q.security | nonempty) // "tls") as $sec
  | transport($net; ($q.host | nonempty); ($q.path | nonempty); (($q.serviceName // $q.service_name) | nonempty); ($q.headerType | nonempty)) as $tr
  | if (valid_hp($u.host; $port) | not) or (($u.user | nonempty) == null) then
      mk("trojan"; $u.frag; ($u.host // ""); ($port // 0); $net; $sec; { unsupported: "некорректная ссылка Trojan" })
    else
      mk("trojan"; $u.frag; $u.host; $port; $net; $sec; {
        type: "trojan", server: $u.host, server_port: $port, password: $u.user,
        tls: tlsobj($sec; $q; $net), transport: $tr })
    end;

# ---- vmess ----
def vmess($line):
  ($line[8:] | split("#")[0] | b64 | fromjson) as $j
  | (($j.net | nonempty) // "tcp") as $net
  | ($j.port | parse_port) as $port
  | (if ($j.tls == "tls" or $j.tls == true) then "tls" else "none" end) as $sec
  | { sni: $j.sni, host: $j.host, alpn: $j.alpn, fp: $j.fp, allowInsecure: (if ($j.allowInsecure | truthy) then "1" else null end) } as $q
  | transport($net; ($j.host | nonempty); ($j.path | nonempty); (($j.serviceName | nonempty) // ($j.path | nonempty)); ($j.type | nonempty)) as $tr
  | if (valid_hp($j.add; $port) | not) or (($j.id | nonempty) == null) then
      mk("vmess"; ($j.ps // ""); ($j.add // ""); ($port // 0); $net; $sec; { unsupported: "некорректная ссылка VMess" })
    else
      mk("vmess"; ($j.ps // ""); $j.add; $port; $net; $sec; {
        type: "vmess", server: $j.add, server_port: $port, uuid: $j.id,
        security: (($j.scy | nonempty) // "auto"), alter_id: (($j.aid | parse_port) // 0),
        tls: tlsobj($sec; $q; $net), transport: $tr })
    end;

# ---- shadowsocks ----
def ss($line):
  ($line | urlparse) as $u
  | (if $u.user != null and $u.user != "" and ($u.user | contains(":")) then
      { m: ($u.user | split(":")[0]), p: ($u.user | split(":")[1:] | join(":")), h: $u.host, port: $u.port, plugin: $u.query.plugin }
    elif $u.userraw != null and $u.userraw != "" then
      ($u.userraw | pct | b64 | split(":")) as $mp
      | { m: $mp[0], p: ($mp[1:] | join(":")), h: $u.host, port: $u.port, plugin: $u.query.plugin }
    else
      ($line[5:] | split("#")[0] | split("?")[0] | b64) as $d
      | ($d | cutlast("@")) as $ua
      | ($ua[1] | cutlast(":")) as $hp
      | ($ua[0] | cut1(":")) as $mp
      | { m: $mp[0], p: ($mp[1] // ""),
          h: ($hp[0] | if . == null then null else (ltrimstr("[") | rtrimstr("]")) end),
          port: ($hp[1] | parse_port), plugin: $u.query.plugin }
    end) as $s
  | mk("ss"; $u.frag; ($s.h // ""); ($s.port // 0); "tcp"; "none";
      if ($s.plugin | nonempty) then { unsupported: "плагин Shadowsocks не поддерживается" }
      elif (valid_hp($s.h; $s.port) | not) or (($s.m | nonempty) == null) then { unsupported: "некорректная ссылка Shadowsocks" }
      else { type: "shadowsocks", server: $s.h, server_port: $s.port, method: $s.m, password: $s.p } end);

# ---- hysteria / hysteria2 ----
def hy1($u):
  $u.query as $q
  | ($u.port // 443) as $port
  | (($u.user | nonempty) // ($q.auth | nonempty) // ($q.password | nonempty)) as $pass
  | if (valid_hp($u.host; $port) | not) then
      mk("hysteria"; $u.frag; ($u.host // ""); ($port // 0); "udp"; "tls"; { unsupported: "некорректная ссылка Hysteria" })
    else
      mk("hysteria"; $u.frag; $u.host; $port; "udp"; "tls"; {
        type: "hysteria", server: $u.host, server_port: $port,
        auth_str: $pass,
        obfs: (if ($q.obfs | nonempty) and ($q.obfs != "none") then ($q["obfs-password"] | nonempty // $q.obfs) else null end),
        tls: { enabled: true, server_name: ($q.sni | nonempty), insecure: (if ($q.allowInsecure | truthy) or ($q.insecure | truthy) then true else null end),
               alpn: (($q.alpn | nonempty) | if . then split(",") else null end) } })
    end;

def hy2($u):
  $u.query as $q
  | ($u.port // 443) as $port
  | (($u.user | nonempty) // ($q.auth | nonempty) // ($q.password | nonempty)) as $pass
  | if (valid_hp($u.host; $port) | not) then
      mk("hysteria2"; $u.frag; ($u.host // ""); ($port // 0); "udp"; "tls"; { unsupported: "некорректная ссылка Hysteria2" })
    else
      mk("hysteria2"; $u.frag; $u.host; $port; "udp"; "tls"; {
        type: "hysteria2", server: $u.host, server_port: $port,
        password: $pass,
        obfs: (if ($q.obfs | nonempty) and ($q.obfs != "none") then { type: $q.obfs, password: ($q["obfs-password"] // "") } else null end),
        tls: { enabled: true, server_name: ($q.sni | nonempty), insecure: (if ($q.allowInsecure | truthy) or ($q.insecure | truthy) then true else null end),
               alpn: (($q.alpn | nonempty) | if . then split(",") else null end) } })
    end;

def link2server:
  strip as $l
  | (($l | cut1("://")[0] | ascii_downcase)) as $sch
  | if $sch == "vless" then vless($l | urlparse)
    elif $sch == "trojan" then trojan($l | urlparse)
    elif $sch == "vmess" then vmess($l)
    elif $sch == "ss" then ss($l)
    elif $sch == "hysteria2" or $sch == "hy2" then hy2($l | urlparse)
    elif $sch == "hysteria" then hy1($l | urlparse)
    else empty end;

def safe(f): try f catch empty;

# ---- Xray-JSON / sing-box outbound разбор ----
def outbound2server($remarks):
  . as $o
  | (($o.protocol // $o.type // "") | ascii_downcase) as $proto_raw
  | (if $proto_raw == "hy2" then "hysteria2" elif $proto_raw == "ss" then "shadowsocks" else $proto_raw end) as $proto
  | select($proto == "vless" or $proto == "vmess" or $proto == "trojan" or $proto == "shadowsocks" or $proto == "hysteria" or $proto == "hysteria2")
  | ($o.streamSettings // {}) as $ss
  | ($ss.network // (if $proto == "hysteria2" or $proto == "hysteria" then "udp" else "tcp" end)) as $net
  | ($ss.security // (if $proto == "hysteria2" or $proto == "hysteria" then "tls" else "none" end)) as $sec
  | ($ss.realitySettings // $ss.tlsSettings // {}) as $ts
  | { sni: ($ts.serverName // $o.tls.server_name // $o.tls.serverName),
      fp: ($ts.fingerprint // $o.tls.utls.fingerprint),
      pbk: ($ts.publicKey // $o.tls.reality.public_key),
      sid: ($ts.shortId // $o.tls.reality.short_id),
      alpn: (($ts.alpn // $o.tls.alpn // []) | if type == "array" then join(",") else . end),
      allowInsecure: (if ($ts.allowInsecure | truthy) or ($o.tls.insecure | truthy) then "1" else null end),
      host: ($ss.wsSettings.headers.Host // $ss.httpupgradeSettings.host // $o.transport.headers.Host // null) } as $q
  | ($ss.wsSettings.path // $ss.httpupgradeSettings.path // $ss.httpSettings.path // $o.transport.path // null) as $path
  | ($ss.grpcSettings.serviceName // $o.transport.service_name // null) as $svc
  | (if $o.transport != null then $o.transport else transport($net; ($q.host | nonempty); ($path | nonempty); ($svc | nonempty); null) end) as $tr
  | ($o.settings.vnext[0] // $o.settings.servers[0] // $o.settings // {}) as $v
  | ($v.users[0] // $v // {}) as $usr
  | ($v.address // $o.settings.address // $o.server // "") as $addr
  | (($v.port // $o.settings.port // $o.server_port) | parse_port) as $port
  | ($remarks | nonempty
     // (if ($o.tag != null and $o.tag != "" and $o.tag != "proxy" and $o.tag != "default" and $o.tag != "DIRECT" and $o.tag != "direct" and $o.tag != "block") then $o.tag else null end)
     // ($o.remarks | nonempty)
     // ($o.ps | nonempty)
     // ($o.tag | nonempty)
     // "") as $name
  | if $proto == "vless" then
      (($usr.id // $o.uuid) | nonempty) as $uid
      | if (valid_hp($addr; $port) | not) or ($uid == null) then
          mk("vless"; $name; ($addr // ""); ($port // 0); $net; $sec; { unsupported: "некорректный outbound VLESS" })
        elif (($usr.encryption // "none") | nonempty // "none") != "none" then
          mk("vless"; $name; $addr; $port; $net; $sec; { unsupported: "VLESS encryption не поддерживается" })
        else
          mk("vless"; $name; $addr; $port; $net; $sec; {
            type: "vless", server: $addr, server_port: $port, uuid: $uid,
            flow: (($usr.flow // $o.flow) | nonempty), packet_encoding: "xudp",
            tls: (if $o.tls != null then $o.tls else tlsobj($sec; $q; $net) end), transport: $tr })
        end
    elif $proto == "vmess" then
      (($usr.id // $o.uuid) | nonempty) as $uid
      | if (valid_hp($addr; $port) | not) or ($uid == null) then
          mk("vmess"; $name; ($addr // ""); ($port // 0); $net; $sec; { unsupported: "некорректный outbound VMess" })
        else
          mk("vmess"; $name; $addr; $port; $net; $sec; {
            type: "vmess", server: $addr, server_port: $port, uuid: $uid,
            security: ($usr.security // $o.security // "auto"),
            alter_id: ((($usr.alterId // $o.alter_id // 0) | parse_port) // 0),
            tls: (if $o.tls != null then $o.tls else tlsobj($sec; $q; $net) end), transport: $tr })
        end
    elif $proto == "trojan" then
      (($usr.password // $o.password) | nonempty) as $pw
      | if (valid_hp($addr; $port) | not) or ($pw == null) then
          mk("trojan"; $name; ($addr // ""); ($port // 0); $net; $sec; { unsupported: "некорректный outbound Trojan" })
        else
          mk("trojan"; $name; $addr; $port; $net; $sec; {
            type: "trojan", server: $addr, server_port: $port, password: $pw,
            tls: (if $o.tls != null then $o.tls else tlsobj($sec; $q; $net) end), transport: $tr })
        end
    elif $proto == "shadowsocks" then
      (($usr.method // $o.settings.method // $o.method) | nonempty) as $meth
      | if (valid_hp($addr; $port) | not) or ($meth == null) then
          mk("ss"; $name; ($addr // ""); ($port // 0); "tcp"; "none"; { unsupported: "некорректный outbound Shadowsocks" })
        else
          mk("ss"; $name; $addr; $port; "tcp"; "none"; {
            type: "shadowsocks", server: $addr, server_port: $port,
            method: $meth,
            password: ($usr.password // $o.settings.password // $o.password // "") })
        end
    elif $proto == "hysteria2" or $proto == "hysteria" then
      ($ss.hysteriaSettings.version // $ss.hysteria2Settings.version // $o.settings.version // $o.version) as $ver_raw
      | (if ($ver_raw == 1 or $ver_raw == "1") then "hysteria" else "hysteria2" end) as $hy_ver
      | ($port // 443) as $hy_port
      | ($usr.password // $usr.auth // $o.settings.password // $o.settings.auth // $ss.hysteriaSettings.auth // $ss.hysteriaSettings.password // $ss.hysteria2Settings.password // $ss.hysteria2Settings.auth // $o.password // $o.auth // $o.auth_str // "") as $pass
      | (if $o.obfs != null then $o.obfs
         elif ($o.settings.obfs | type) == "object" then $o.settings.obfs
         elif ($ss.hysteriaSettings.obfs | type) == "object" then $ss.hysteriaSettings.obfs
         elif ($ss.hysteria2Settings.obfs | type) == "object" then $ss.hysteria2Settings.obfs
         elif (($o.settings.obfs | type) == "string") and ($o.settings.obfs != "") then { type: "salamander", password: $o.settings.obfs }
         elif (($ss.hysteriaSettings.obfs | type) == "string") and ($ss.hysteriaSettings.obfs != "") then { type: "salamander", password: $ss.hysteriaSettings.obfs }
         elif (($ss.hysteria2Settings.obfs | type) == "string") and ($ss.hysteria2Settings.obfs != "") then { type: "salamander", password: $ss.hysteria2Settings.obfs }
         elif ($o.settings.obfsPassword | nonempty) then { type: "salamander", password: $o.settings.obfsPassword }
         elif ($ss.hysteriaSettings.obfsPassword | nonempty) then { type: "salamander", password: $ss.hysteriaSettings.obfsPassword }
         elif ($o.obfs_password | nonempty) then { type: "salamander", password: $o.obfs_password }
         else null end) as $obfs_obj
      | (if $o.tls != null then
           ($o.tls + (if ($o.tls.alpn == null or (($o.tls.alpn | type) == "array" and ($o.tls.alpn | length) == 0)) then { alpn: ["h3"] } else {} end))
         else { enabled: true,
                server_name: ($q.sni | nonempty // $addr),
                insecure: (if ($q.allowInsecure | truthy) then true else null end),
                alpn: (if ($q.alpn | nonempty) then ($q.alpn | split(",")) else ["h3"] end) } end) as $tls_obj
      | if (valid_hp($addr; $hy_port) | not) then
          mk($hy_ver; $name; ($addr // ""); ($hy_port // 0); "udp"; "tls"; { unsupported: ("некорректный outbound " + $hy_ver) })
        elif $hy_ver == "hysteria" then
          (if ($obfs_obj | type) == "object" then ($obfs_obj.password | nonempty // $obfs_obj.type | nonempty)
           elif ($obfs_obj | type) == "string" then ($obfs_obj | nonempty)
           else null end) as $hy1_obfs
          | mk("hysteria"; $name; $addr; $hy_port; "udp"; "tls"; {
              type: "hysteria", server: $addr, server_port: $hy_port,
              auth_str: $pass, obfs: $hy1_obfs, tls: $tls_obj })
        else
          mk("hysteria2"; $name; $addr; $hy_port; "udp"; "tls"; {
            type: "hysteria2", server: $addr, server_port: $hy_port,
            password: $pass, obfs: $obfs_obj, tls: $tls_obj,
            up_mbps: ($o.settings.up_mbps // $o.up_mbps // null),
            down_mbps: ($o.settings.down_mbps // $o.down_mbps // null) })
        end
    else empty end;

# Обратная совместимость
def xray2server($remarks): outbound2server($remarks);

def is_proxy_proto:
  . as $p
  | ($p == "vless" or $p == "vmess" or $p == "trojan" or $p == "shadowsocks" or $p == "ss" or $p == "hysteria" or $p == "hysteria2" or $p == "hy2");

def json2servers:
  (if type == "array" then .[] else . end)
  | . as $cfg
  | if type == "object" and ($cfg | (has("remarks") or has("ps"))) and ($cfg | has("outbounds")) then
      ($cfg.remarks // $cfg.ps) as $remarks
      | (($cfg.outbounds // [])
         | map(select(((.protocol // .type // "") | ascii_downcase) as $pr | ($pr | is_proxy_proto)))
         | first // empty)
      | safe(outbound2server($remarks))
    elif ($cfg | has("outbounds")) and ($cfg.outbounds | type == "array") then
      $cfg.outbounds[]
      | select(((.protocol // .type // "") | ascii_downcase) as $pr | ($pr | is_proxy_proto))
      | safe(outbound2server(""))
    elif ($cfg | has("protocol")) or ($cfg | has("type")) then
      safe($cfg | outbound2server($cfg.remarks // $cfg.ps // ""))
    else
      empty
    end;

def emit: [((.outbound // del(.name)) | tojson), tojson] | join("\t");

# ---- точка входа ----
if $mode == "json" then (inputs | json2servers | emit)
else (inputs | safe(link2server) | emit) end
