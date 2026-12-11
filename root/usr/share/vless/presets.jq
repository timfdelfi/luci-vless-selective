# presets.jq — готовые наборы сервисов для режима «Только выбранные сервисы» и список РФ.
# Подключается из build.jq, probe.sh (include "presets") и из /usr/bin/vless (selective-lists).
# Ключи должны совпадать с PRESET_KEYS в /usr/bin/vless и списком в интерфейсе.

def ru_suffixes: [
  ".ru", ".su", ".xn--p1ai", ".xn--80asehdb", ".xn--80aswg",
  "yandex.net", "yandex.com", "yandex.by", "yandex.kz", "yastatic.net", "ya.cc",
  "vk.com", "vk.me", "vkuser.net", "vkuservideo.net", "vkuseraudio.net", "vkuserlive.net", "vkuserphoto.net",
  "userapi.com", "vk-cdn.net", "cdn-vk.net",
  "sberbank.com", "mycdn.me", "avito.st", "wbstatic.net", "2gis.com"
];

def presets: {
  telegram: {
    domains: ["telegram.org", "t.me", "telegram.me", "telegram.dog", "tx.me",
              "telegram-cdn.org", "cdn-telegram.org", "tdesktop.com", "telesco.pe",
              "telegra.ph", "tg.dev", "fragment.com", "graph.org", "comments.app",
              "telegram.space", "ton.org"],
    # Telegram ходит по IP-адресам напрямую (звонки, MTProto, загрузка медиа),
    # одних доменов мало. Официальные диапазоны core.telegram.org/resources/cidr.txt
    # (AS59930, AS62014, AS62041) + 95.161.64.0/20 (TM-SUBNETS, AS62041).
    cidrs: ["91.108.4.0/22", "91.108.8.0/22", "91.108.12.0/22", "91.108.16.0/22", "91.108.20.0/22",
            "91.108.56.0/22", "91.105.192.0/23", "149.154.160.0/20", "185.76.151.0/24",
            "95.161.64.0/20"]
  },
  youtube: {
    domains: ["youtube.com", "youtu.be", "yt.be", "youtube-nocookie.com", "youtubekids.com",
              "googlevideo.com", "ytimg.com", "ggpht.com", "yt3.googleusercontent.com",
              "youtubei.googleapis.com", "youtubeembeddedplayer.googleapis.com",
              "wide-youtube.l.google.com", "ytimg.l.google.com",
              "youtube-ui.l.google.com", "yt-video-upload.l.google.com",
              "jnn-pa.googleapis.com"]
  },
  discord: {
    domains: ["discord.com", "discord.gg", "discord.app", "discord.co", "discord.design",
              "discord.dev", "discord.gift", "discord.gifts", "discord.media", "discord.new",
              "discord.store", "discord.tools", "dis.gd", "discordapp.com", "discordapp.net",
              "discordcdn.com", "discordstatus.com", "discord-activities.com",
              "discordactivities.com", "discordpartygames.com", "discordsays.com",
              "discordmerch.com", "discordsez.com",
              "discord-attachments-uploads-prd.storage.googleapis.com"],
    # Голосовые серверы Discord (Google Cloud EU RTC + Discord/i3D.net AS49544 RTC)
    cidrs: ["35.217.0.0/16", "66.22.192.0/18", "138.128.136.0/21", "5.200.14.128/25"]
  },
  meta: {
    domains: ["facebook.com", "fb.com", "fb.me", "m.me", "fbcdn.net", "fbsbx.com",
              "facebook.net", "messenger.com", "instagram.com", "cdninstagram.com",
              "instagr.am", "ig.me", "whatsapp.com", "whatsapp.net", "whatsapp.biz",
              "wa.me", "threads.net", "threads.com", "meta.com", "meta.ai", "oculus.com"],
    # Основные IPv4-блоки Meta Platforms (AS32934) для звонков WhatsApp и прямых подключений
    cidrs: ["31.13.24.0/21", "31.13.64.0/18", "66.220.144.0/20", "69.63.176.0/20",
            "69.171.224.0/19", "129.134.0.0/16", "157.240.0.0/16", "163.70.128.0/17",
            "173.252.64.0/18", "179.60.192.0/22", "185.60.216.0/22"]
  },
  x: {
    domains: ["twitter.com", "x.com", "t.co", "twimg.com", "twttr.com", "twttr.net",
              "pscp.tv", "periscope.tv", "tweetdeck.com", "twitter.biz"]
  },
  ai: {
    domains: [
      # OpenAI / ChatGPT / Sora
      "openai.com", "chatgpt.com", "chat.com", "sora.com", "oaistatic.com", "oaistatsig.com",
      "oaiusercontent.com", "chatgpt.livekit.cloud",
      # Anthropic / Claude
      "anthropic.com", "claude.ai", "claude.com", "clau.de", "claudeusercontent.com",
      # Perplexity / xAI / Microsoft Copilot
      "perplexity.ai", "perplexity.com", "pplx.ai", "grok.com", "x.ai",
      "copilot.microsoft.com", "sydney.bing.com",
      # Coding AI (GitHub Copilot, Cursor, Codeium/Windsurf)
      "githubcopilot.com", "copilot-proxy.githubusercontent.com", "cursor.sh", "cursor.com",
      "cursorapi.com", "cursor-cdn.com", "codeium.com", "windsurf.com",
      # Google AI Studio, Gemini, DeepMind, Antigravity, Cloud Code, NotebookLM, Jules
      "generativelanguage.googleapis.com", "geller-pa.googleapis.com",
      "proactivebackend-pa.googleapis.com", "robinfrontend-pa.googleapis.com",
      "aisandbox-pa.googleapis.com", "modelarmor.googleapis.com",
      "aicode.googleapis.com", "businessaicode.googleapis.com", "aida.googleapis.com",
      "aiplatform.googleapis.com", "cloudaicompanion.googleapis.com",
      "cloudcode-pa.googleapis.com", "daily-cloudcode-pa.googleapis.com",
      "antigravity-pa.googleapis.com", "antigravity.googleapis.com",
      "antigravity.google", "antigravity.google.com", "antigravity-unleash.goog",
      "alkalicore-pa.clients6.google.com", "alkalimakersuite-pa.clients6.google.com",
      "webchannel-alkalimakersuite-pa.clients6.google.com",
      "alkalimakersuiteapplets.pa.googleapis.com", "cloudcode-pa.clients6.google.com",
      "geminiweb-pa.clients6.google.com", "geminiweb-pa.clients.google.com",
      "appsgenaiserver-pa.googleapis.com", "appsgenaiserver-pa.clients6.google.com",
      "clients6.google.com", "notebooklm-pa.googleapis.com", "notebooklm.googleapis.com",
      "gemini.google", "gemini.google.com", "gemini.gstatic.com",
      "aistudio.google.com", "ai.studio", "ai.google.dev", "generativeai.google",
      "makersuite.google.com", "deepmind.google", "deepmind.com",
      "notebooklm.google", "notebooklm.google.com", "labs.google", "labs.google.com",
      "jules.google", "jules.google.com", "opal.google", "opal.google.com",
      "stitch.withgoogle.com", "bard.google.com", "gemma.ai",
      # Другие ИИ-сервисы и API
      "mistral.ai", "groq.com", "poe.com", "huggingface.co", "hf.co", "cohere.com", "cohere.ai",
      "deepseek.com", "openrouter.ai", "elevenlabs.io", "midjourney.com",
      "suno.com", "suno.ai", "character.ai",
      # Проверка внешнего IP для ИИ-сервера
      "api.ipify.org"
    ]
  },
  adult: {
    domains: ["pornhub.com", "phncdn.com", "xvideos.com", "xvideos-cdn.com", "xnxx.com",
              "xnxx-cdn.com", "xhamster.com", "xhcdn.com", "redtube.com", "rdtcdn.com",
              "youporn.com", "ypncdn.com", "spankbang.com", "sb-cd.com", "eporner.com",
              "onlyfans.com", "chaturbate.com", "highwebmedia.com", "mmcdn.com",
              "stripchat.com", "doppiocdn.com", "doppiocdn.net", "doppiocdn.org"]
  },
  tiktok: {
    domains: ["tiktok.com", "tiktokcdn.com", "tiktokcdn-eu.com", "tiktokcdn-us.com",
              "tiktokv.com", "tiktokv.eu", "tiktokv.us", "tiktokw.eu", "tiktokw.us",
              "tiktokd.net", "tiktokd.org", "tiktokeu-cdn.com", "tiktokrow-cdn.com",
              "tiktok-row.net", "tiktokvapp.com", "tiktok.org", "tik-tokapi.com",
              "ttlivecdn.com", "ttcdn-us.com", "ttoverseaus.net", "ttwstatic.com",
              "musical.ly", "muscdn.com", "byteoversea.com", "ibytedtos.com",
              "ibyteimg.com", "ipstatp.com", "sgsnssdk.com", "bytedance.com",
              "bytedapm.com", "bytegoofy.com", "bytegecko.com", "bytescm.com",
              "byteeffectsvc.com"],
    # Выделенные подсети ByteDance / TikTok (AS396986, AS138699) без общих облаков AWS/Alibaba
    cidrs: ["130.44.212.0/22", "139.177.224.0/19", "147.160.176.0/20", "103.136.220.0/22"]
  }
};
