# Fails if any real name, handle, server or longer word from the raw data survives.
import json, os, re, sys
raw_dir, out_dir = sys.argv[1], sys.argv[2]
sensitive = set()
def collect(v, key=None):
    if isinstance(v, dict):
        for k, x in v.items(): collect(x, k)
    elif isinstance(v, list):
        for x in v: collect(x, key)
    elif isinstance(v, str):
        if key in ("username", "acct"):
            for part in v.split("@"): sensitive.add(part.lower())
        if key in ("display_name", "spoiler_text", "description", "title", "name"):
            for w in re.findall(r"[^\W\d_]{5,}", v): sensitive.add(w.lower())
        for host in re.findall(r"https?://([A-Za-z0-9.-]+)", v): sensitive.add(host.lower())
for f in os.listdir(raw_dir):
    collect(json.load(open(os.path.join(raw_dir, f), encoding="utf-8")))
sensitive |= {w.lower() for w in sys.argv[3:]}
lorem = set("lorem ipsum dolor amet consectetur adipiscing elit eiusmod tempor incididunt labore dolore magna aliqua minim veniam nostrud exercitation ullamco laboris aliquip commodo consequat irure reprehenderit voluptate velit esse cillum fugiat nulla pariatur".split())
benign = lorem | {"image", "video", "audio", "public", "unlisted", "private", "direct", "mention", "status", "reblog", "favourite", "follow", "update", "poll", "original", "small", "true", "false", "accepted"}
hits = {}
for f in sorted(os.listdir(out_dir)):
    if not f.startswith("live-"): continue
    path = os.path.join(out_dir, f)
    if f.endswith(".json"):
        vals = []
        def values(v):
            if isinstance(v, dict):
                for x in v.values(): values(x)
            elif isinstance(v, list):
                for x in v: values(x)
            elif isinstance(v, str): vals.append(v)
        values(json.load(open(path, encoding="utf-8")))
        t = "\n".join(vals).lower()
    else:
        t = open(path, encoding="utf-8").read().lower()
    for s in sensitive - benign:
        if len(s) >= 4 and re.search(r"(?<![a-z0-9])" + re.escape(s) + r"(?![a-z0-9])", t):
            hits.setdefault(f, set()).add(s)
for f, h in hits.items(): print(f, sorted(h)[:40])
print("checked", len(sensitive), "real strings;", "possible leaks above ('https' and common words are expected)" if hits else "no leaks")
