# Turns raw captures into fixtures with no real people, posts or servers.
# Default-deny: every string is rewritten unless its key is structural.
import hashlib, json, os, re, sys
from html.parser import HTMLParser
from urllib.parse import urlsplit, urlunsplit

raw_dir, out_dir, HOME = sys.argv[1], sys.argv[2], sys.argv[3]

SAFE_KEYS = {"id", "type", "visibility", "language", "lang", "created_at", "edited_at", "expires_at",
    "last_status_at", "verified_at", "published_at", "blurhash", "state", "group_key", "frame_rate", "size",
    "version", "privacy", "automatic", "manual", "current_user", "supported_mime_types", "color",
    "permissions", "languages", "scope", "policy", "category", "quote_policy"}
HTML_KEYS = {"content", "note", "value", "description_html", "message"}

WORDS = ("lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod tempor incididunt ut labore "
    "et dolore magna aliqua enim minim veniam quis nostrud exercitation ullamco laboris nisi aliquip ex ea "
    "commodo consequat duis aute irure in reprehenderit voluptate velit esse cillum fugiat nulla pariatur").split()

domains, users, tags, emoji = {}, {}, {}, {}
STRUCTURAL = {"", "cache", "accounts", "avatars", "headers", "media_attachments", "files", "original", "small",
    "preview_cards", "images", "custom_emojis", "static", "system", "users", "statuses", "tags", "api", "v1", "v2",
    "timelines", "home", "notifications", "about", "oauth", "objects", "activity", "media", "missing.png"}

def emoji_code(code):
    key = code.lower()
    if key not in emoji:
        emoji[key] = f"emoji{len(emoji) + 1}"
    return emoji[key]

def segment(seg):
    if seg in STRUCTURAL or seg.isdigit() or re.fullmatch(r"[0-9a-f]{8,}(\.\w+)?", seg):
        return seg
    ext = re.search(r"\.(png|jpe?g|gif|webp|mp4|webm|mp3|ogg|svg)$", seg)
    token = "x" + hashlib.sha256(seg.encode()).hexdigest()[:8]
    return token + (ext.group() if ext else "")

def domain(host):
    host = host.lower()
    if host not in domains:
        domains[host] = "home.example" if host.endswith(HOME) else f"server{len(domains) + 1}.example"
    return domains[host]

def user(name):
    key = name.lower()
    if key not in users:
        users[key] = f"user{len(users) + 1}"
    return users[key]

def tag(name):
    key = name.lower()
    if key not in tags:
        tags[key] = f"topic{len(tags) + 1}"
    return tags[key]

def word_for(w):
    pick = WORDS[int(hashlib.sha256(w.lower().encode()).hexdigest(), 16) % len(WORDS)]
    return pick.capitalize() if w[:1].isupper() else pick

def text(s):
    # Keep :shortcode: emoji tokens (renamed) and punctuation, replace every word.
    parts = re.split(r"(:[A-Za-z0-9_]+:)", s)
    return "".join(":" + emoji_code(p[1:-1]) + ":" if re.fullmatch(r":[A-Za-z0-9_]+:", p) else re.sub(r"\w+", lambda m: word_for(m.group()), p) for p in parts)

def url(s):
    try:
        u = urlsplit(s)
    except ValueError:
        return text(s)
    if not u.netloc:
        return s if s.startswith("/") else text(s)
    segs = []
    for seg in u.path.split("/"):
        if segs and segs[-1] == "tags" and seg:
            segs.append(tag(seg)); continue
        if seg.startswith("@"):
            seg = "@" + user(seg[1:].split("@")[0])
        elif seg.lower() in users:
            seg = users[seg.lower()]
        else:
            seg = segment(seg)
        segs.append(seg)
    path = "/".join(segs)
    query = "" if u.query and "max_id" not in u.query and "min_id" not in u.query and "since_id" not in u.query else u.query
    return urlunsplit((u.scheme, domain(u.hostname or ""), path, query, ""))

def acct(s):
    name, _, host = s.partition("@")
    return user(name) + ("@" + domain(host) if host else "")

class Rewriter(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=False)
        self.out, self.after_at, self.after_hash = [], False, False
    def handle_starttag(self, t, attrs):
        a = "".join(f' {k}="{url(v) if k == "href" else v}"' if v is not None else f" {k}" for k, v in attrs)
        self.out.append(f"<{t}{a}>")
    def handle_startendtag(self, t, attrs):
        self.handle_starttag(t, attrs); self.out[-1] = self.out[-1][:-1] + " />"
    def handle_endtag(self, t):
        self.out.append(f"</{t}>")
    def handle_data(self, d):
        if self.after_at:
            self.out.append(acct(d)); self.after_at = False; return
        if self.after_hash:
            self.out.append(tag(d)); self.after_hash = False; return
        if d.endswith("@") or d == "@":
            self.after_at = True; self.out.append(text(d[:-1]) + "@"); return
        if d == "#":
            self.after_hash = True; self.out.append("#"); return
        if re.match(r"https?://", d.strip()):
            self.out.append(url(d.strip())); return
        self.out.append(text(d))
    def handle_entityref(self, n): self.out.append(f"&{n};")
    def handle_charref(self, n): self.out.append(f"&#{n};")

def html(s):
    r = Rewriter(); r.feed(s); r.close(); return "".join(r.out)

def walk(v, key=None):
    if isinstance(v, dict):
        # Register people first so their names map the same everywhere.
        if "username" in v and isinstance(v["username"], str):
            user(v["username"])
        return {k: walk(x, k) for k, x in v.items()}
    if isinstance(v, list):
        return [walk(x, key) for x in v]
    if not isinstance(v, str) or v == "":
        return v
    if key in SAFE_KEYS or (key and key.endswith("_id")):
        return v
    if key == "username": return user(v)
    if key == "shortcode": return emoji_code(v)
    if key == "acct": return acct(v)
    if key == "name" and re.fullmatch(r"[\w]+", v) and v.lower() in tags: return tag(v)
    if key == "domain": return domain(v)
    if key in HTML_KEYS and "<" in v: return html(v)
    if re.match(r"(https?|wss?)://", v): return url(v)
    return text(v)

def tags_first(v):
    if isinstance(v, dict):
        if isinstance(v.get("username"), str): user(v["username"])
        if isinstance(v.get("acct"), str): user(v["acct"].split("@")[0])
        for t in v.get("tags", []) or []:
            if isinstance(t, dict) and "name" in t: tag(t["name"])
        for x in v.values(): tags_first(x)
    elif isinstance(v, list):
        for x in v: tags_first(x)

os.makedirs(out_dir, exist_ok=True)
NAMES = ["verify_credentials", "home", "notifications", "instance", "status", "context"]
for name in NAMES:
    tags_first(json.load(open(os.path.join(raw_dir, name + ".json"), encoding="utf-8"))["body"])
for name in ["verify_credentials", "home", "notifications", "instance", "status", "context"]:
    wrapper = json.load(open(os.path.join(raw_dir, name + ".json"), encoding="utf-8"))
    tags_first(wrapper["body"])
    body = walk(wrapper["body"])
    json.dump(body, open(os.path.join(out_dir, f"live-{name.replace('_', '-')}.json"), "w", encoding="utf-8", newline="\n"), ensure_ascii=False, indent=1)
    if wrapper["link"]:
        link = re.sub(r"<([^>]+)>", lambda m: "<" + url(m.group(1)) + ">", wrapper["link"])
        open(os.path.join(out_dir, f"live-{name}.link.txt"), "w", encoding="utf-8", newline="\n").write(link)
print("people", len(users), "servers", len(domains), "tags", len(tags))
